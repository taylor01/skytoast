import AppKit
import SpriteKit

/// The scene: a static starfield with toasters and toast crossing on a shallow
/// downward diagonal.
///
/// Depth is the organising idea. Every flyer draws one `Depth` value and derives
/// everything from it — size, speed, draw order, and how far the sky washes it out.
/// Tying speed to size is what makes the field read as three-dimensional: near
/// toasters overtake distant ones instead of the whole flock sliding at one rate.
///
/// Each instance seeds itself from the system RNG, so two displays hosting two
/// `SkyToastView`s get independent populations rather than mirrored motion.
final class SkyToastScene: SKScene {
    static let skyColor = NSColor.rgb(2, 2, 8)

    /// Shared flight path: everything travels down and to the left, as the original
    /// did. `heading` is the only thing to change to fly the other way — the spawn
    /// edges, travel distance and artwork mirroring all follow from its sign.
    private enum Flight {
        static let descent: Double = 0.33     // ~19 degrees below horizontal
        static let heading: CGFloat = -1      // -1 leftward, +1 rightward
        static let dx = heading * CGFloat(cos(descent))
        static let dy = CGFloat(-sin(descent))
        /// The toaster is drawn leading with its lever end and trailing its wings
        /// leftward, so leftward flight needs no mirroring at all.
        static var facing: CGFloat { dx < 0 ? 1 : -1 }
    }

    /// 0 is the far distance, 1 is right up against the glass.
    private struct Depth {
        let value: CGFloat

        /// Biased toward the far end — a volume of sky holds far more distant
        /// objects than close ones, and an even spread looks strangely flat.
        static func random() -> Depth {
            Depth(value: CGFloat(pow(Double.random(in: 0...1), 1.4)))
        }

        var scale: CGFloat { 0.34 + 0.92 * value }
        var speed: CGFloat { 42 + 130 * value }
        var z: CGFloat { 10 + 80 * value }
        var haze: CGFloat { 0.34 * (1 - value) }
    }

    private let maxToasters: Int
    private let maxToast: Int
    private let starCount: Int

    /// Every toaster design found on disk. Spawns pick from these at random, so a new
    /// body or wing set joins the flock as soon as its folder is dropped into Assets.
    /// `designFilter` narrows that to one, for evaluating a design on its own.
    private let designs: [ToasterDesign]

    private var sky: SKSpriteNode?
    private var stars: SKNode?
    private var isBuilt = false

    init(size: CGSize, maxToasters: Int, starCount: Int, designFilter: String? = nil) {
        let all = ToasterDesign.discoverAll()
        if let designFilter, !designFilter.isEmpty {
            let needle = designFilter.lowercased()
            let picked = all.filter { $0.name.lowercased().contains(needle) }
            designs = picked.isEmpty ? all : picked
            if picked.isEmpty { NSLog("SkyToast: no design matches '%@', using all", designFilter) }
        } else {
            designs = all
        }
        self.maxToasters = maxToasters
        // The original's sky runs roughly two slices of toast per toaster.
        self.maxToast = max(3, maxToasters * 2)
        self.starCount = starCount
        super.init(size: size)
        scaleMode = .resizeFill
        backgroundColor = SkyToastScene.skyColor
    }

    required init?(coder: NSCoder) { nil }

    override func didMove(to view: SKView) {
        super.didMove(to: view)
        buildIfNeeded()
    }

    /// Populate the sky. Separate from `didMove(to:)` because `SKRenderer` never calls
    /// that — it renders a scene without a view — and the offscreen capture path in
    /// `Tools/main.swift` would otherwise photograph an empty sky.
    func buildIfNeeded() {
        guard !isBuilt else { return }
        isBuilt = true
        rebuildBackground()
        prewarm()
        startSpawning()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        guard isBuilt else { return }
        rebuildBackground()
    }

    // MARK: - Background

    /// An explicit sky node rather than relying solely on `backgroundColor`, so the
    /// scene renders identically when captured offscreen via `SKView.texture(from:)`.
    private func rebuildBackground() {
        sky?.removeFromParent()
        let sky = SKSpriteNode(color: SkyToastScene.skyColor, size: size)
        sky.position = CGPoint(x: size.width / 2, y: size.height / 2)
        sky.zPosition = -1000
        addChild(sky)
        self.sky = sky

        stars?.removeAllActions()
        stars?.removeFromParent()
        let stars = StarField.build(size: size, count: starCount)
        addChild(stars)
        self.stars = stars
    }

    // MARK: - Spawning

    private func startSpawning() {
        removeAction(forKey: "spawnToasters")
        // Diagonal flight gives shorter crossings than a straight run across the
        // width, so this has to outpace the old left-to-right rate to keep the sky
        // populated; the cap is what actually limits the flock.
        run(.repeatForever(.sequence([
            .run { [weak self] in self?.spawnToaster(entering: true) },
            .wait(forDuration: 0.9, withRange: 0.7),
        ])), withKey: "spawnToasters")

        // Toast that drifts in on its own, not just what gets popped mid-flight.
        removeAction(forKey: "spawnToast")
        run(.repeatForever(.sequence([
            .wait(forDuration: 0.7, withRange: 0.6),
            .run { [weak self] in self?.spawnDriftingToast(entering: true) },
        ])), withKey: "spawnToast")
    }

    /// Seed the sky mid-flight so the first frame — and the System Settings
    /// thumbnail, which only lives for a moment — is never empty.
    private func prewarm() {
        for _ in 0..<max(3, (maxToasters * 3) / 4) {
            spawnToaster(entering: false)
        }
        for _ in 0..<max(2, maxToast / 2) {
            spawnDriftingToast(entering: false)
        }
    }

    private func liveCount<T: SKNode>(of type: T.Type) -> Int {
        children.reduce(0) { $0 + ($1 is T ? 1 : 0) }
    }

    private func spawnToaster(entering: Bool) {
        guard liveCount(of: Toaster.self) < maxToasters,
              let design = designs.randomElement() else { return }

        let depth = Depth.random()
        guard let toaster = Toaster(design: design, scaleFactor: depth.scale,
                                    haze: depth.haze, facing: Flight.facing) else { return }

        // Clear the edge by the whole rig, wings included, not just the body.
        let radius = design.canvas.width * Toaster.canvasToPoints * depth.scale * 0.5
        let start = entering ? entryPoint(radius: radius) : interiorPoint()

        toaster.position = start
        toaster.zPosition = depth.z
        addChild(toaster)

        launch(toaster, from: start, radius: radius, speed: depth.speed)
        // Near toasters bob a little more, matching their apparent size.
        toaster.startBobbing(amplitude: 3 + 7 * depth.value, period: .random(in: 2.4...4.2))

        if Double.random(in: 0...1) < 0.3 {   // ~30% carry toast
            toaster.onEject = { [weak self] point in
                self?.spawnToast(at: point, depth: depth, ejected: true)
            }
            toaster.startEjectingToast()
        }
    }

    private func spawnDriftingToast(entering: Bool) {
        let depth = Depth.random()
        let radius = Toast.artSize.width * depth.scale
        let point = entering ? entryPoint(radius: radius) : interiorPoint()
        spawnToast(at: point, depth: depth, ejected: false)
    }

    private func spawnToast(at point: CGPoint, depth: Depth, ejected: Bool) {
        guard liveCount(of: Toast.self) < maxToast else { return }

        let toast = Toast(scaleFactor: depth.scale * 0.85, haze: depth.haze)
        toast.position = point
        toast.zPosition = depth.z - 0.5
        addChild(toast)

        // A slice is lighter than the machine that threw it, so it trails behind.
        launch(toast, from: point,
               radius: Toast.artSize.width * depth.scale,
               speed: depth.speed * 0.72)
        toast.startDrifting(pop: ejected ? 14 + 22 * depth.value : 0)
    }

    // MARK: - Flight path

    /// Sends a node down the shared diagonal until it is clear of the scene, then
    /// removes it.
    private func launch(_ node: SKNode, from start: CGPoint, radius: CGFloat, speed: CGFloat) {
        let margin = radius + 24
        let toSideEdge = Flight.dx > 0
            ? (size.width + margin - start.x) / Flight.dx
            : (start.x + margin) / -Flight.dx
        let toBottomEdge = (start.y + margin) / -Flight.dy
        let distance = max(1, min(toSideEdge, toBottomEdge))

        node.run(.sequence([
            .move(by: CGVector(dx: Flight.dx * distance, dy: Flight.dy * distance),
                  duration: TimeInterval(distance / speed)),
            .removeFromParent(),
        ]))
    }

    /// A point on one of the two upstream edges, weighted by how much of the flow
    /// actually crosses each — otherwise a diagonal field starves the top corner.
    private func entryPoint(radius: CGFloat) -> CGPoint {
        let margin = radius + 24
        let throughSide = (size.height + margin) * abs(Flight.dx)
        let throughTop = (size.width + margin) * abs(Flight.dy)

        if CGFloat.random(in: 0...(throughSide + throughTop)) < throughSide {
            // Everything sinks, so there is no point starting below the frame.
            return CGPoint(x: Flight.dx > 0 ? -margin : size.width + margin,
                           y: .random(in: 0...(size.height + margin)))
        }
        let alongTop: ClosedRange<CGFloat> = Flight.dx > 0
            ? -margin...size.width
            : 0...(size.width + margin)
        return CGPoint(x: .random(in: alongTop), y: size.height + margin)
    }

    private func interiorPoint() -> CGPoint {
        CGPoint(x: .random(in: 0...size.width), y: .random(in: 0...size.height))
    }
}
