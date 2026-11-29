import AppKit

/// Which corner the flock comes from. The classic is top right: everything travels
/// down and to the left. The spawn edges, the travel and the artwork mirroring all
/// follow from the two signs here.
enum FlightDirection: String, CaseIterable {
    case fromTopRight, fromTopLeft, fromBottomRight, fromBottomLeft

    var title: String {
        switch self {
        case .fromTopRight: return "Top right (classic)"
        case .fromTopLeft: return "Top left"
        case .fromBottomRight: return "Bottom right"
        case .fromBottomLeft: return "Bottom left"
        }
    }

    /// -1 flies leftward, +1 rightward.
    var horizontal: CGFloat {
        self == .fromTopRight || self == .fromBottomRight ? -1 : 1
    }

    /// -1 sinks, +1 climbs.
    var vertical: CGFloat {
        self == .fromTopRight || self == .fromTopLeft ? -1 : 1
    }

    /// ~19 degrees off horizontal.
    static let slope: Double = 0.33

    var dx: CGFloat { horizontal * CGFloat(cos(FlightDirection.slope)) }
    var dy: CGFloat { vertical * CGFloat(sin(FlightDirection.slope)) }

    /// The toaster is drawn leading with its lever end and trailing its wings
    /// leftward, so leftward flight needs no mirroring at all.
    var facing: CGFloat { horizontal < 0 ? 1 : -1 }
}

/// 0 is the far distance, 1 is right up against the glass.
struct Depth {
    let value: CGFloat

    /// Biased toward the far end — a volume of sky holds far more distant
    /// objects than close ones, and an even spread looks strangely flat.
    static func random() -> Depth {
        Depth(value: CGFloat(pow(Double.random(in: 0...1), 1.4)))
    }

    var scale: CGFloat { 0.34 + 0.92 * value }
    var speed: CGFloat { 42 + 130 * value }
    var haze: CGFloat { 0.34 * (1 - value) }
}

/// One toaster or slice of toast, described completely enough that any number of
/// scenes can draw it and agree. Nothing here is a node: where it is, how its wings
/// sit and how far it has bobbed are all functions of the sky's clock.
struct Flyer {
    enum Kind {
        case toaster(design: Int)
        case toast(burnt: Bool)
    }

    let id: Int
    let kind: Kind
    let depth: Depth
    let origin: CGPoint
    let birth: TimeInterval
    let velocity: CGVector
    /// Half the flyer's reach, for clearing an edge completely.
    let radius: CGFloat

    var driftAmplitude: CGFloat = 0
    var driftPeriod: TimeInterval = 1
    var driftPhase: Double = 0
    /// Where in the wingbeat this toaster started, 0..<1.
    var wingPhase: Double = 0
    /// Upward kick of a slice that was just thrown out of a slot.
    var pop: CGFloat = 0
    var nextEject: TimeInterval?
    /// When this slice began its somersault, if it ever has.
    var tumbleStart: TimeInterval?

    /// One full turn, end over end.
    static let tumbleDuration: TimeInterval = 1.15

    /// How far through its somersault a slice is, 0...1, or nil when it is flying flat.
    func tumbleProgress(at time: TimeInterval) -> CGFloat? {
        guard let tumbleStart else { return nil }
        let u = (time - tumbleStart) / Flyer.tumbleDuration
        return u >= 0 && u < 1 ? CGFloat(u) : nil
    }

    /// The turn itself, in radians. It eases away from flat and back into it, but
    /// only half-heartedly: a flipped slice spends most of the turn at full rate.
    func tumbleAngle(at time: TimeInterval) -> CGFloat? {
        guard let u = tumbleProgress(at: time) else { return nil }
        let eased = 0.45 * u + 0.55 * u * u * (3 - 2 * u)
        return 2 * .pi * eased
    }

    /// The little hop a slice takes to make room for the turn.
    func tumbleLift(at time: TimeInterval) -> CGFloat {
        guard let u = tumbleProgress(at: time) else { return 0 }
        return 12 * sin(.pi * u)
    }

    var isToast: Bool {
        if case .toast = kind { return true }
        return false
    }

    func position(at time: TimeInterval) -> CGPoint {
        let age = CGFloat(time - birth)
        return CGPoint(x: origin.x + velocity.dx * age, y: origin.y + velocity.dy * age)
    }

    /// A slow rise and fall, separate from and much longer than the wingbeat. In the
    /// toaster's own units, before its depth scale.
    func drift(at time: TimeInterval) -> CGFloat {
        let turn = (time - birth) / driftPeriod + driftPhase
        return driftAmplitude * CGFloat(1 - cos(2 * .pi * turn)) / 2
    }

    /// The pop of an ejected slice: a quick rise, then settling most of the way back.
    func popOffset(at time: TimeInterval) -> CGFloat {
        guard pop > 0 else { return 0 }
        let age = time - birth
        if age < 0.45 {
            let u = CGFloat(max(0, age) / 0.45)
            return pop * (1 - (1 - u) * (1 - u))
        }
        let u = CGFloat(min(1, (age - 0.45) / 1.8))
        return pop * (1 - 0.8 * u * u * (3 - 2 * u))
    }
}

/// The flock, as a model with no nodes in it.
///
/// A screensaver gets one view per display, and SpriteKit cannot put one node in two
/// scenes. So the flock lives here instead, in one coordinate space covering every
/// display, and each scene draws the part of it that falls in its own view. A toaster
/// leaving one display arrives on the next because both scenes are reading the same
/// `Flyer`.
///
/// The space is AppKit's global screen space, in points with y up — which is also how
/// SpriteKit lays out a scene, so a scene only has to subtract its view's origin.
final class Sky {
    private(set) var flyers: [Flyer] = []
    let designs: [ToasterDesign]
    private(set) var direction: FlightDirection
    private(set) var bounds: CGRect

    /// True for the sky every display shares: its bounds track the screen arrangement.
    private let followsScreens: Bool
    private let baseToasters: Int
    private var maxToasters: Int
    private var maxToast: Int
    /// How much sky there is, in displays' worth. Scales the flock and the spawn rate.
    private var density: Double = 1

    private var nextID = 0
    private var lastNow: TimeInterval?
    private var offset: TimeInterval = 0
    private var nextToaster: TimeInterval = 0
    private var nextToast: TimeInterval = 0
    private var nextScreenCheck: TimeInterval = 0
    private var nextTumble: TimeInterval = 0
    /// The parts of `bounds` that can actually be seen: each display, or all of it.
    private var visibleFrames: [CGRect] = []

    /// Seconds between one somersault ending and the next beginning. Rare on purpose;
    /// the preview harness shortens it so the flip can be looked at.
    static var tumbleInterval: ClosedRange<TimeInterval> = 14...40

    private static let all = NSHashTable<Sky>.weakObjects()
    private static weak var sharedSky: Sky?

    /// The sky all of a screensaver's displays draw from. Held weakly: it lasts as
    /// long as some scene is using it, and the next activation starts a fresh one.
    static func shared() -> Sky {
        if let sharedSky { return sharedSky }
        let sky = Sky(designs: ToasterDesign.discoverAll(), bounds: .zero,
                      maxToasters: 18, direction: Settings.direction, followsScreens: true)
        sharedSky = sky
        return sky
    }

    /// Turn every live sky round, the settings thumbnail included.
    static func apply(direction: FlightDirection) {
        for sky in all.allObjects { sky.restart(direction: direction) }
    }

    init(designs: [ToasterDesign], bounds: CGRect, maxToasters: Int,
         direction: FlightDirection, followsScreens: Bool = false) {
        self.designs = designs
        self.bounds = bounds
        self.direction = direction
        self.followsScreens = followsScreens
        baseToasters = maxToasters
        self.maxToasters = maxToasters
        // The original's sky runs roughly two slices of toast per toaster.
        maxToast = max(3, maxToasters * 2)
        visibleFrames = [bounds]
        if followsScreens { measureScreens() }
        Sky.all.add(self)
    }

    /// For a sky that belongs to one scene and is simply that scene's size.
    func resize(to size: CGSize) {
        guard !followsScreens else { return }
        bounds = CGRect(origin: .zero, size: size)
        visibleFrames = [bounds]
    }

    private func measureScreens() {
        let frames = NSScreen.screens.map(\.frame)
        guard let first = frames.first else { return }
        visibleFrames = frames
        bounds = frames.dropFirst().reduce(first) { $0.union($1) }
        // Sized by the box round every display, since that is the space being flown
        // through, against the largest single display.
        let largest = frames.map { $0.width * $0.height }.max() ?? 1
        density = min(4, max(1, Double(bounds.width * bounds.height / max(1, largest))))
        maxToasters = Int((Double(baseToasters) * density).rounded())
        maxToast = max(3, maxToasters * 2)
    }

    // MARK: - Clock

    /// Moves the flock on to `now` — a scene's own frame time — and returns the same
    /// instant on the sky's clock, which is what every `Flyer` function takes.
    ///
    /// Several scenes call this each frame with times a few milliseconds apart; only a
    /// later time than any seen before does any work. A long gap is a sleep or a pause
    /// rather than time the flock flew through, so it is taken out of the clock.
    @discardableResult
    func advance(to now: TimeInterval) -> TimeInterval {
        guard let last = lastNow else {
            lastNow = now
            offset = now
            populate(at: 0)
            return 0
        }
        if now > last {
            let gap = now - last
            if gap > 0.5 { offset += gap - 1.0 / 60 }
            lastNow = now
            step(to: now - offset)
        }
        return now - offset
    }

    private func restart(direction: FlightDirection) {
        self.direction = direction
        flyers.removeAll()
        if let lastNow { populate(at: lastNow - offset) }
    }

    /// Seed the sky mid-flight so the first frame — and the System Settings
    /// thumbnail, which only lives for a moment — is never empty.
    private func populate(at time: TimeInterval) {
        for _ in 0..<max(3, (maxToasters * 3) / 4) { spawnToaster(entering: false, at: time) }
        for _ in 0..<max(2, maxToast / 2) { spawnDriftingToast(entering: false, at: time) }
        nextToaster = time + .random(in: 0.55...1.25) / density
        nextToast = time + .random(in: 0.4...1.0) / density
        nextScreenCheck = time + 1
        nextTumble = time + .random(in: Sky.tumbleInterval) / 2
    }

    private func step(to time: TimeInterval) {
        if followsScreens, time >= nextScreenCheck {
            measureScreens()
            nextScreenCheck = time + 1
        }

        flyers.removeAll { hasLeft($0, at: time) }

        for index in flyers.indices {
            guard let due = flyers[index].nextEject, time >= due else { continue }
            flyers[index].nextEject = time + .random(in: 4...8)
            eject(from: flyers[index], at: time)
        }

        if time >= nextTumble { startTumble(at: time) }

        // Never more than a second of catching up, however far the clock jumped.
        nextToaster = max(nextToaster, time - 1)
        while time >= nextToaster {
            spawnToaster(entering: true, at: time)
            nextToaster += .random(in: 0.55...1.25) / density
        }
        nextToast = max(nextToast, time - 1)
        while time >= nextToast {
            spawnDriftingToast(entering: true, at: time)
            nextToast += .random(in: 0.4...1.0) / density
        }
    }

    // MARK: - Spawning

    private func count(toasters: Bool) -> Int {
        flyers.reduce(0) {
            if case .toaster = $1.kind { return $0 + (toasters ? 1 : 0) }
            return $0 + (toasters ? 0 : 1)
        }
    }

    private func spawnToaster(entering: Bool, at time: TimeInterval) {
        guard count(toasters: true) < maxToasters, !designs.isEmpty else { return }
        let index = Int.random(in: 0..<designs.count)
        let depth = Depth.random()

        // Clear the edge by the whole rig, wings included, not just the body.
        let radius = designs[index].canvas.width * Toaster.canvasToPoints * depth.scale * 0.5
        var flyer = Flyer(id: takeID(), kind: .toaster(design: index), depth: depth,
                          origin: entering ? entryPoint(radius: radius) : interiorPoint(),
                          birth: time, velocity: velocity(speed: depth.speed), radius: radius)
        // Near toasters bob a little more, matching their apparent size.
        flyer.driftAmplitude = 3 + 7 * depth.value
        flyer.driftPeriod = .random(in: 2.4...4.2)
        flyer.driftPhase = .random(in: 0..<1)
        flyer.wingPhase = .random(in: 0..<1)
        if Double.random(in: 0...1) < 0.3 {   // ~30% carry toast
            flyer.nextEject = time + .random(in: 4...8)
        }
        flyers.append(flyer)
    }

    private func spawnDriftingToast(entering: Bool, at time: TimeInterval) {
        let depth = Depth.random()
        let radius = Toast.artSize.width * depth.scale
        spawnToast(at: entering ? entryPoint(radius: radius) : interiorPoint(),
                   depth: depth, pop: 0, time: time)
    }

    private func spawnToast(at point: CGPoint, depth: Depth, pop: CGFloat, time: TimeInterval) {
        guard count(toasters: false) < maxToast else { return }
        // A slice is lighter than the machine that threw it, so it trails behind.
        var flyer = Flyer(id: takeID(), kind: .toast(burnt: Double.random(in: 0...1) < 0.16),
                          depth: depth, origin: point, birth: time,
                          velocity: velocity(speed: depth.speed * 0.72),
                          radius: Toast.artSize.width * depth.scale)
        flyer.pop = pop
        flyers.append(flyer)
    }

    /// A slice leaves just above the lid, over the body pivot. Worked out here rather
    /// than asked of a node, because no one scene's node is the toaster.
    private func eject(from toaster: Flyer, at time: TimeInterval) {
        let scale = toaster.depth.scale
        let units = Toaster.canvasToPoints * scale
        var slot = toaster.position(at: time)
        slot.x += direction.facing * .random(in: -60...60) * units
        slot.y += 120 * units + toaster.drift(at: time) * scale
        spawnToast(at: slot, depth: toaster.depth, pop: 14 + 22 * toaster.depth.value, time: time)
    }

    /// Once in a while one slice — only ever one — turns a somersault. It is picked
    /// from those in plain view with room to finish the turn there, since a flip in
    /// the gap between two displays is a flip nobody saw.
    private func startTumble(at time: TimeInterval) {
        let end = time + Flyer.tumbleDuration
        let candidates = flyers.indices.filter { index in
            let flyer = flyers[index]
            guard case .toast = flyer.kind, time - flyer.birth > 2.5 else { return false }
            let reach = -(flyer.radius + 30)
            return visibleFrames.contains { frame in
                let inner = frame.insetBy(dx: reach, dy: reach)
                return inner.contains(flyer.position(at: time))
                    && inner.contains(flyer.position(at: end))
            }
        }
        guard let index = candidates.randomElement() else {
            nextTumble = time + 2
            return
        }
        flyers[index].tumbleStart = time
        nextTumble = end + .random(in: Sky.tumbleInterval)
    }

    private func takeID() -> Int {
        nextID += 1
        return nextID
    }

    // MARK: - Flight path

    private func velocity(speed: CGFloat) -> CGVector {
        CGVector(dx: direction.dx * speed, dy: direction.dy * speed)
    }

    /// Past either downstream edge, and so never coming back.
    private func hasLeft(_ flyer: Flyer, at time: TimeInterval) -> Bool {
        let margin = flyer.radius + 24
        let point = flyer.position(at: time)
        let pastSide = direction.horizontal < 0 ? point.x < bounds.minX - margin
                                                : point.x > bounds.maxX + margin
        let pastEnd = direction.vertical < 0 ? point.y < bounds.minY - margin
                                             : point.y > bounds.maxY + margin
        return pastSide || pastEnd
    }

    /// A point on one of the two upstream edges, weighted by how much of the flow
    /// actually crosses each — otherwise a diagonal field starves the upstream corner.
    private func entryPoint(radius: CGFloat) -> CGPoint {
        let margin = radius + 24
        let throughSide = (bounds.height + margin) * abs(direction.dx)
        let throughEnd = (bounds.width + margin) * abs(direction.dy)

        let sideX = direction.horizontal < 0 ? bounds.maxX + margin : bounds.minX - margin
        let endY = direction.vertical < 0 ? bounds.maxY + margin : bounds.minY - margin

        if CGFloat.random(in: 0...(throughSide + throughEnd)) < throughSide {
            // Nothing flies back upstream, so there is no point starting beyond the
            // downstream edge.
            let low = direction.vertical < 0 ? bounds.minY : bounds.minY - margin
            let high = direction.vertical < 0 ? bounds.maxY + margin : bounds.maxY
            return CGPoint(x: sideX, y: .random(in: low...high))
        }
        let low = direction.horizontal < 0 ? bounds.minX : bounds.minX - margin
        let high = direction.horizontal < 0 ? bounds.maxX + margin : bounds.maxX
        return CGPoint(x: .random(in: low...high), y: endY)
    }

    private func interiorPoint() -> CGPoint {
        CGPoint(x: .random(in: bounds.minX...bounds.maxX),
                y: .random(in: bounds.minY...bounds.maxY))
    }
}
