import AppKit
import SpriteKit

/// The scene: a static starfield, and a window onto a `Sky` of toasters and toast
/// crossing on a shallow diagonal.
///
/// Depth is the organising idea. Every flyer draws one `Depth` value and derives
/// everything from it — size, speed, draw order, and how far the sky washes it out.
/// Tying speed to size is what makes the field read as three-dimensional: near
/// toasters overtake distant ones instead of the whole flock sliding at one rate.
///
/// The scene owns no flock. The `Sky` does, and this draws whichever of its flyers
/// fall inside the view. Given a sky of its own it is a self-contained scene the size
/// of its view; given the shared one it is one display's part of a sky that spans
/// them all, and a toaster flying off its edge carries on into the next display.
final class SkyToastScene: SKScene {
    static let skyColor = NSColor.rgb(2, 2, 8)

    /// Room in the draw order for one flyer. Must exceed the deepest layer inside a
    /// `Toaster`, which is the near wing at 30 plus a few for a posed wing's shapes.
    private static let band: CGFloat = 100

    private let sky: Sky
    private let ownsSky: Bool
    private let starCount: Int

    /// Where this scene's bottom-left corner sits in the sky. Normally read from the
    /// view's place on screen; set by hand for offscreen rendering, which has no view.
    var originOverride: CGPoint?

    private var backdrop: SKSpriteNode?
    private var stars: SKNode?
    private let world = SKNode()
    private var nodes: [Int: SKNode] = [:]
    private var isBuilt = false

    private var lastUpdate: TimeInterval?
    private var epoch: TimeInterval = 0

    /// - Parameter sky: the flock to draw. Nil builds a private one the size of the
    ///   scene, which is what a preview thumbnail or a single capture wants.
    init(size: CGSize, maxToasters: Int, starCount: Int, designFilter: String? = nil,
         sky: Sky? = nil, direction: FlightDirection? = nil) {
        if let sky {
            self.sky = sky
            ownsSky = false
        } else {
            // Every toaster design found on disk. Spawns pick from these at random, so
            // a new body or wing set joins the flock as soon as its folder is dropped
            // into Assets. `designFilter` narrows that, for judging one on its own.
            var designs = ToasterDesign.discoverAll()
            if let designFilter, !designFilter.isEmpty {
                let needle = designFilter.lowercased()
                let picked = designs.filter { $0.name.lowercased().contains(needle) }
                if picked.isEmpty {
                    NSLog("SkyToast: no design matches '%@', using all", designFilter)
                } else {
                    designs = picked
                }
            }
            self.sky = Sky(designs: designs, bounds: CGRect(origin: .zero, size: size),
                           maxToasters: maxToasters,
                           direction: direction ?? Settings.direction)
            ownsSky = true
        }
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

    /// Separate from `didMove(to:)` because `SKRenderer` never calls that — it renders
    /// a scene without a view — and the offscreen capture path in `Tools/main.swift`
    /// would otherwise photograph an empty sky.
    func buildIfNeeded() {
        guard !isBuilt else { return }
        isBuilt = true
        addChild(world)
        rebuildBackground()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        if ownsSky { sky.resize(to: size) }
        guard isBuilt else { return }
        rebuildBackground()
    }

    // MARK: - Background

    /// An explicit sky node rather than relying solely on `backgroundColor`, so the
    /// scene renders identically when captured offscreen.
    private func rebuildBackground() {
        backdrop?.removeFromParent()
        let backdrop = SKSpriteNode(color: SkyToastScene.skyColor, size: size)
        backdrop.position = CGPoint(x: size.width / 2, y: size.height / 2)
        backdrop.zPosition = -1000
        addChild(backdrop)
        self.backdrop = backdrop

        stars?.removeAllActions()
        stars?.removeFromParent()
        let stars = StarField.build(size: size, count: starCount)
        addChild(stars)
        self.stars = stars
    }

    // MARK: - Drawing the sky

    /// This scene's bottom-left corner, in the sky's coordinates.
    private var origin: CGPoint {
        if ownsSky { return .zero }
        if let originOverride { return originOverride }
        guard let view, let window = view.window else { return .zero }
        return window.convertToScreen(view.convert(view.bounds, to: nil)).origin
    }

    override func update(_ currentTime: TimeInterval) {
        guard isBuilt else { return }
        let time = sky.advance(to: currentTime)

        // The wingbeat is played from a baked atlas with one frame per refresh, and
        // only looks smooth if each toaster's clock lands on frame centres. A flyer's
        // age does not: it was born on some other display's frame, or between two. So
        // the beat runs on this scene's own frame clock, started from the flyer's age
        // rounded to a whole frame — at most half a frame out from the next display.
        if lastUpdate == nil || currentTime - lastUpdate! > 0.5 { epoch = currentTime }
        lastUpdate = currentTime
        let local = currentTime - epoch

        let origin = self.origin
        world.position = CGPoint(x: -origin.x, y: -origin.y)
        let visible = CGRect(origin: origin, size: size)

        // Draw order is the flyer's rank by depth, in bands far wider than a toaster is
        // deep. A toaster is a stack of layers — far wing, body, near wing — and
        // SpriteKit adds a child's z to its parent's, so that stack takes up a range.
        // With z read straight off the depth, a slice of toast a shade nearer than a
        // toaster landed inside the range: in front of the body, behind the near wing.
        let ranked = sky.flyers.sorted { a, b in
            if a.depth.value != b.depth.value { return a.depth.value < b.depth.value }
            // A slice just thrown shares its toaster's depth, and comes out behind it.
            if a.isToast != b.isToast { return a.isToast }
            return a.id < b.id
        }

        var seen = Set<Int>()
        for (rank, flyer) in ranked.enumerated() {
            let point = flyer.position(at: time)
            // Only what could show here gets a node. Three displays do not each need
            // the whole flock, and because a flyer's state is all a function of time, a
            // node built late is indistinguishable from one built at the start.
            let reach = flyer.radius + 80
            guard visible.insetBy(dx: -reach, dy: -reach).contains(point) else { continue }
            guard let node = nodes[flyer.id] ?? makeNode(for: flyer) else { continue }
            seen.insert(flyer.id)
            node.position = point
            node.zPosition = CGFloat(rank + 1) * SkyToastScene.band

            if let toaster = node as? Toaster {
                let base = (time - flyer.birth) - local
                toaster.advance(wingTime: local + (base * 60).rounded() / 60,
                                drift: flyer.drift(at: time))
            } else if let toast = node as? Toast {
                toast.lift = flyer.popOffset(at: time) + flyer.tumbleLift(at: time)
                toast.tumble = flyer.tumbleAngle(at: time)
            }
        }

        for (id, node) in nodes where !seen.contains(id) {
            node.removeFromParent()
            nodes[id] = nil
        }
    }

    private func makeNode(for flyer: Flyer) -> SKNode? {
        let node: SKNode
        switch flyer.kind {
        case .toaster(let index):
            guard sky.designs.indices.contains(index),
                  let toaster = Toaster(design: sky.designs[index],
                                        scaleFactor: flyer.depth.scale,
                                        haze: flyer.depth.haze,
                                        facing: sky.direction.facing,
                                        wingPhase: flyer.wingPhase) else { return nil }
            node = toaster
        case .toast(let burnt):
            let toast = Toast(scaleFactor: flyer.depth.scale * 0.85,
                              haze: flyer.depth.haze, burnt: burnt)
            node = toast
        }
        nodes[flyer.id] = node
        world.addChild(node)
        return node
    }
}
