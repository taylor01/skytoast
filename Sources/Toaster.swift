import AppKit
import SpriteKit

/// A winged toaster, assembled from a `ToasterDesign` manifest.
///
/// Layers back to front: far wing, body, near wing. Each wing rotates about its own
/// hinge rather than its centre, which is what stops it sliding as it beats — the
/// hinge becomes the sprite's `anchorPoint` and the attachment point its `position`,
/// which is SpriteKit's way of expressing `translate(attach) · rotate · translate(-hinge)`.
///
/// Node structure, outermost first:
///
///     Toaster        <- scene moves this along the flight path; carries depth scale
///       driftNode    <- slow drift bob, independent of the wingbeat
///         rig        <- authoring canvas scaled to points; carries body pitch
///           content  <- offset so the body pivot sits at the rig's origin
///
/// The splits matter: the flight path, the drift and the wingbeat bob all move the
/// toaster vertically, and two `moveBy`/position writes on one node fight each other.
final class Toaster: SKNode {
    /// Authoring canvas units to points. The manifest is drawn at ~4x the size these
    /// render at, so a design's numbers stay readable while the sky stays in points.
    static let canvasToPoints: CGFloat = 0.22

    private let driftNode = SKNode()
    private let content = SKNode()
    private let rig = SKNode()

    private let contentHome: CGPoint
    private let design: ToasterDesign
    private var near: WingRig?
    private var far: WingRig?
    private var proceduralWings: [ProceduralWing] = []

    /// Called with the scene-space position of the slot when this toaster pops a
    /// slice. The scene owns toast spawning, since it owns the flight path.
    var onEject: ((CGPoint) -> Void)?

    /// Where a slice leaves the toaster, in canvas coordinates: just above the lid,
    /// over the body pivot.
    private var slotInCanvas: CGPoint {
        CGPoint(x: design.body.position[0],
                y: design.canvas.height - design.body.position[1] + 120)
    }

    /// - Parameters:
    ///   - haze: how much distance washes this toaster toward the sky colour; the
    ///     cheap atmospheric-perspective cue that sells depth.
    ///   - facing: the artwork faces left — lever leading, wings trailing — so
    ///     leftward flight passes 1 and only rightward flight mirrors. Mirroring the
    ///     root flips the whole subtree, wing rotations included, so the beat still
    ///     reads correctly either way.
    init?(design: ToasterDesign, scaleFactor: CGFloat, haze: CGFloat, facing: CGFloat) {
        self.design = design

        guard let bodyTexture = design.texture(design.body.src) else { return nil }

        let canvasHeight = design.canvas.height
        /// Manifest points are top-left origin; SpriteKit's are bottom-left.
        func fromCanvas(_ point: [CGFloat]) -> CGPoint {
            CGPoint(x: point[0], y: canvasHeight - point[1])
        }

        let bodyHome = fromCanvas(design.body.position)
        contentHome = CGPoint(x: -bodyHome.x, y: -bodyHome.y)

        super.init()

        setScale(scaleFactor)
        xScale *= facing

        addChild(driftNode)
        driftNode.addChild(rig)
        rig.setScale(Toaster.canvasToPoints)
        rig.addChild(content)
        content.position = contentHome

        let bodyNode = SKSpriteNode(texture: bodyTexture)
        bodyNode.anchorPoint = CGPoint(x: design.body.pivot[0] / bodyTexture.size().width,
                                       y: 1 - design.body.pivot[1] / bodyTexture.size().height)
        bodyNode.position = bodyHome
        bodyNode.zPosition = 20

        // A design either draws its wings from artwork or generates them from the
        // joint rig; the two paths do not mix within one design.
        var farWing: WingRig?
        var nearWing: WingRig?
        var procedural: [ProceduralWing] = []

        func makeProcedural(_ spec: ToasterDesign.Procedural, far: Bool) -> ProceduralWing {
            // The manifest is read in exactly one place, `ToasterDesign.resolveWing`, so
            // the art-sheet tools cannot build a rig the screensaver does not.
            let resolved = design.resolveWing(spec, far: far)
            let wing = ProceduralWing(resolved: resolved, far: far, haze: haze)
            wing.zRotation = resolved.mountRotation
            wing.position = fromCanvas(spec.attachToBody)
            wing.zPosition = far ? 10 : 30
            return wing
        }

        if let spec = design.wings.far.procedural {
            procedural.append(makeProcedural(spec, far: true))
        } else if let attach = design.wings.far.attachToBody {
            farWing = WingRig(design.wings.far, design: design, at: fromCanvas(attach), z: 10)
            for node in farWing!.attachables { node.zPosition = 10 }
        }
        if let spec = design.wings.near.procedural {
            procedural.append(makeProcedural(spec, far: false))
        } else if let attach = design.wings.near.attachToBody {
            nearWing = WingRig(design.wings.near, design: design, at: fromCanvas(attach), z: 30)
            for node in nearWing!.attachables { node.zPosition = 30 }
        }
        // The far wing is across the body, so it takes the sky's light less directly.
        for sprite in farWing?.sprites ?? [] {
            sprite.color = .black
            sprite.colorBlendFactor = 0.22
        }

        for node in farWing?.attachables ?? [] { content.addChild(node) }
        for wing in procedural where wing.zPosition < 20 { content.addChild(wing) }
        content.addChild(bodyNode)
        for node in nearWing?.attachables ?? [] { content.addChild(node) }
        for wing in procedural where wing.zPosition > 20 { content.addChild(wing) }

        if let shadow = design.shadow, let texture = design.texture(shadow.src) {
            let node = SKSpriteNode(texture: texture)
            node.position = fromCanvas(shadow.position)
            node.zPosition = 0
            node.alpha = shadow.opacity ?? 0.5
            if let scale = shadow.scale, scale.count == 2 {
                node.xScale = scale[0]
                node.yScale = scale[1]
            }
            content.addChild(node)
        }

        for sprite in (farWing?.sprites ?? []) + [bodyNode] + (nearWing?.sprites ?? []) {
            sprite.color = .black
            sprite.colorBlendFactor = min(0.8, sprite.colorBlendFactor + haze)
        }
        // Generated wings take haze as a tint on their own sprite, at construction — see
        // `ProceduralWing.init`. Fading them with node alpha instead, which is what this
        // did while they were shape nodes, makes a distant wing see-through.

        self.near = nearWing
        self.far = farWing
        self.proceduralWings = procedural
        startWingbeat()
    }

    required init?(coder: NSCoder) { nil }

    // MARK: - Animation

    /// Drives the wing angle, the wingbeat bob and the body pitch from the manifest's
    /// keyframes. One action for all three keeps them in phase; interpolating rather
    /// than stepping is what removes the mechanical click at each key.
    private func startWingbeat() {
        // Generated wings run their own stroke shape; they only need the clock.
        if !proceduralWings.isEmpty, near == nil, far == nil {
            // Exactly the manifest's cycle, with no rate jitter. The atlas bakes one frame
            // per display refresh for this period (`WingAtlas.frameCount(for:)`), and
            // stretching an individual toaster's cycle by ±8% pulls its frame grid off the
            // refresh grid — which is precisely the judder that grid was aligned to remove.
            // A flock still avoids beating in unison, on the random phase offset below;
            // varying the rate as well is not worth reintroducing the stutter for.
            let cycle = (design.flap?.cycleMs ?? 850) / 1000
            // A whole number of atlas frames, so every toaster's clock lands on frame
            // centres rather than somewhere random between two — a toaster whose offset
            // happened to fall near a boundary flickered between neighbouring frames.
            let frames = max(1, proceduralWings.map(\.frameCount).max() ?? 1)
            let offset = Double(Int.random(in: 0..<frames)) / Double(frames)
            // One action that outlives the toaster, not one per beat repeated. A repeated
            // action restarts its clock each cycle and whatever it overshot by is dropped,
            // so the beat slips against the refresh grid a little every cycle and the
            // slip shows up as a held or skipped frame at the wrap.
            let lifetime: TimeInterval = 24 * 60 * 60
            let tick = SKAction.customAction(withDuration: lifetime) { [weak self] _, elapsed in
                guard let self else { return }
                let f = offset + Double(elapsed) / cycle
                for wing in self.proceduralWings { wing.update(cycleFraction: f) }
                if let flap = self.design.flap {
                    // The body is lowest mid-downstroke and highest mid-recovery: lift
                    // peaks where the wing is moving fastest, and position runs half a
                    // cycle behind the force that drives it.
                    let wave = CGFloat(sin(2 * .pi * (f - floor(f))))
                    self.rig.zRotation = (flap.pitchDeg ?? 0) * wave * .pi / 180
                    self.content.position = CGPoint(x: self.contentHome.x,
                                                    y: self.contentHome.y - (flap.bobPx ?? 0) * wave)
                }
            }
            run(.repeatForever(tick), withKey: "wingbeat")
            return
        }
        guard let near, let far else { return }
        // Start somewhere random in the cycle, so a flock never beats in unison.
        let offset = Double.random(in: 0...1)
        let jitter = Double.random(in: 0.92...1.08)

        if let flap = design.flap {
            let duration = flap.cycleMs / 1000 * jitter
            let beat = SKAction.customAction(withDuration: duration) { [weak self] _, elapsed in
                guard let self else { return }
                let phase = offset + Double(elapsed) / duration
                near.applyContinuous(phase: phase, flap: flap)
                far.applyContinuous(phase: phase, flap: flap)
                for wing in self.proceduralWings { wing.update(cycleFraction: phase) }
                let bob = flap.bobPx ?? 0, pitch = flap.pitchDeg ?? 0
                // One smooth turn of the body per beat, in step with the wings.
                let wave = CGFloat(sin(2 * .pi * (phase - floor(phase))))
                self.rig.zRotation = pitch * wave * .pi / 180
                self.content.position = CGPoint(x: self.contentHome.x,
                                                y: self.contentHome.y - bob * wave)
            }
            run(.repeatForever(beat), withKey: "wingbeat")
            return
        }

        guard let track = design.animation else { return }
        let duration = track.durationMs / 1000 * jitter
        // A few milliseconds of lag on the far wing takes the mechanical symmetry off.
        let lag = Double.random(in: 0.015...0.025) / duration
        let beat = SKAction.customAction(withDuration: duration) {
            [weak self] _, elapsed in
            guard let self else { return }
            let phase = offset + Double(elapsed) / duration

            near.apply(phase: phase, fallback: track.wingAnglesDeg)
            far.apply(phase: phase - lag, fallback: track.wingAnglesDeg)
            self.rig.zRotation = sampleCyclic(track.pitchDeg, at: phase) * .pi / 180
            self.content.position = CGPoint(x: self.contentHome.x,
                                            y: self.contentHome.y
                                               - sampleCyclic(track.bobPx, at: phase))
        }
        run(.repeatForever(beat), withKey: "wingbeat")
    }

    /// A slow drift, separate from and much longer than the wingbeat.
    func startBobbing(amplitude: CGFloat, period: TimeInterval) {
        let up = SKAction.moveBy(x: 0, y: amplitude, duration: period / 2)
        let down = SKAction.moveBy(x: 0, y: -amplitude, duration: period / 2)
        up.timingMode = .easeInEaseOut
        down.timingMode = .easeInEaseOut
        driftNode.run(.sequence([
            .wait(forDuration: .random(in: 0...period)),
            .repeatForever(.sequence([up, down])),
        ]))
    }

    func startEjectingToast() {
        let eject = SKAction.run { [weak self] in self?.ejectToast() }
        run(.repeatForever(.sequence([
            .wait(forDuration: 6, withRange: 4),   // every 4-8s
            eject,
        ])), withKey: "eject")
    }

    private func ejectToast() {
        guard let scene else { return }
        var slot = slotInCanvas
        slot.x += .random(in: -60...60)
        onEject?(scene.convert(slot, from: content))
    }
}

extension Toaster {
    /// Freezes the rig at a given point in the wingbeat. Used only by the art sheet:
    /// judging wing placement against a random live frame is hopeless.
    func poseForArtSheet(phase: Double) {
        removeAction(forKey: "wingbeat")
        // Generated wings build their geometry in `update`, so freezing the actions
        // without posing them leaves empty paths and no wings at all.
        for wing in proceduralWings { wing.update(cycleFraction: phase) }
        if !proceduralWings.isEmpty, near == nil, far == nil { return }
        if let flap = design.flap {
            near?.applyContinuous(phase: phase, flap: flap)
            far?.applyContinuous(phase: phase, flap: flap)
            return
        }
        guard let track = design.animation else { return }
        near?.apply(phase: phase, fallback: track.wingAnglesDeg)
        far?.apply(phase: phase, fallback: track.wingAnglesDeg)
        rig.zRotation = sampleCyclic(track.pitchDeg, at: phase) * .pi / 180
    }
}

/// One wing, in either of two forms.
///
/// A **single-shape** wing is one sprite rotated through the design's angle track —
/// cheap, but a rigid rotation can never show a wing folding.
///
/// A **posed** wing stacks one sprite per shape (up / neutral / down) on the same
/// hinge and crossfades between them while rotating, following its own keys. That is
/// what buys the fold; the cost is that mid-crossfade both shapes are partly visible,
/// so the blend is eased and kept short rather than run flat across each segment.
final class WingRig {
    private(set) var sprites: [SKSpriteNode] = []

    private let keys: [ToasterDesign.WingKey]
    private let byPose: [String: SKSpriteNode]
    private let phaseOffset: Double
    private let trim: CGFloat
    private let blendWindow: Double
    private let baseScale: CGFloat

    /// Continuous rig: the node the whole wing rotates about, and one pivot node per
    /// layer nested inside it. Nesting is what keeps the layers attached — each
    /// layer's lag is a rotation about its own pivot *within* the root's frame, so
    /// the root can never separate from the feathers however hard it swings.
    private var rootNode: SKNode?
    private var layers: [(pivot: SKNode, sprite: SKSpriteNode, spec: ToasterDesign.RigLayer)] = []

    init(_ wing: ToasterDesign.Wing, design: ToasterDesign, at position: CGPoint, z: CGFloat) {
        phaseOffset = wing.timingOffset ?? wing.phase ?? 0
        trim = (wing.angleOffsetDeg ?? 0) * .pi / 180
        keys = wing.keys ?? []
        blendWindow = min(1, max(0.001, wing.poseBlend ?? 0.42))
        baseScale = wing.scale ?? 1

        // Only sprite-backed wings reach here, so a hinge is always present; the
        // fallback keeps a malformed manifest from crashing the screensaver.
        let hinge = wing.hingeInAsset ?? [0, 0]
        func makeSprite(_ src: String) -> SKSpriteNode? {
            guard let texture = design.texture(src) else { return nil }
            let node = SKSpriteNode(texture: texture)
            node.anchorPoint = CGPoint(x: hinge[0] / texture.size().width,
                                       y: 1 - hinge[1] / texture.size().height)
            node.position = position
            node.zPosition = z
            node.setScale(wing.scale ?? 1)
            return node
        }

        var built: [String: SKSpriteNode] = [:]
        if let rig = wing.rig {
            let frame = rig.assetViewBox     // x, y, width, height in viewBox units
            let root = SKNode()
            root.position = position
            root.zPosition = z
            root.setScale(wing.scale ?? 1)
            rootNode = root

            /// viewBox units to root-local points: y flips, because the authoring
            /// frame counts downward and SpriteKit counts up.
            func offsetFromRoot(_ point: [CGFloat]) -> CGPoint {
                CGPoint(x: point[0] - rig.rootPivot[0], y: -(point[1] - rig.rootPivot[1]))
            }

            var sprites: [SKSpriteNode] = []
            for (index, layer) in rig.layers.enumerated() {
                guard let texture = design.texture(layer.src) else { continue }
                let pivotNode = SKNode()
                pivotNode.position = offsetFromRoot(layer.pivot)
                pivotNode.zPosition = CGFloat(index)

                let sprite = SKSpriteNode(texture: texture)
                // Anchor the layer's own pivot over its pivot node. Every layer shares
                // one frame, so this is the only place the frame is needed.
                sprite.anchorPoint = CGPoint(x: (layer.pivot[0] - frame[0]) / frame[2],
                                             y: 1 - (layer.pivot[1] - frame[1]) / frame[3])
                if let peak = layer.alphaPeak { sprite.alpha = 0; _ = peak }
                pivotNode.addChild(sprite)
                root.addChild(pivotNode)
                sprites.append(sprite)
                layers.append((pivotNode, sprite, layer))
            }
            self.sprites = sprites
            byPose = [:]
            return
        }

        if let poses = wing.poses {
            for (name, src) in poses {
                guard let node = makeSprite(src) else { continue }
                node.alpha = 0
                built[name] = node
            }
        } else if let src = wing.src, let node = makeSprite(src) {
            built[""] = node
        }
        byPose = built
        // Stable order, so z-fighting between equal zPositions is at least consistent.
        sprites = built.keys.sorted().compactMap { built[$0] }
    }

    /// The nodes this wing contributes to the scene: the rig root if it has one,
    /// otherwise the pose sprites.
    var attachables: [SKNode] { rootNode.map { [$0] } ?? sprites }

    func apply(phase: Double, fallback: [CGFloat]) {
        let t = phase + phaseOffset
        guard !keys.isEmpty else {
            let angle = sampleCyclic(fallback, at: t) * .pi / 180 + trim
            for sprite in sprites { sprite.zRotation = angle }
            return
        }

        let cycle = t - floor(t)
        var index = keys.lastIndex { $0.t <= cycle } ?? keys.count - 1
        if index == keys.count - 1 { index = max(0, keys.count - 2) }
        let a = keys[index], b = keys[index + 1]
        let span = max(0.0001, b.t - a.t)
        let u = min(1, max(0, (cycle - a.t) / span))

        // Angle stays linear within a segment: the keys are unevenly spaced on purpose,
        // and that spacing is what makes the downstroke read as the power stroke.
        let angle = (a.angleDeg + (b.angleDeg - a.angleDeg) * CGFloat(u)) * .pi / 180 + trim
        let squash = (a.squash ?? 1) + ((b.squash ?? 1) - (a.squash ?? 1)) * CGFloat(u)
        for sprite in sprites {
            sprite.zRotation = angle
            sprite.yScale = baseScale * squash
        }

        guard a.pose != b.pose else {
            for (name, sprite) in byPose { sprite.show(name == a.pose ? 1 : 0) }
            return
        }
        // A blend window of zero means a true frame animation: each shape holds for
        // its whole slot and cuts to the next, rather than swapping at the midpoint.
        let blend: CGFloat
        if blendWindow <= 0.002 {
            blend = 0
        } else {
            // Otherwise hold each shape, then swap over the middle of the segment. A
            // blend spread across the whole segment leaves both half-visible throughout.
            let raw = min(1, max(0, (u - (1 - blendWindow) / 2) / blendWindow))
            blend = CGFloat(raw * raw * (3 - 2 * raw))
        }
        for (name, sprite) in byPose {
            sprite.show(name == a.pose ? 1 - blend : (name == b.pose ? blend : 0))
        }
    }
}


private extension SKSpriteNode {
    /// Hides rather than merely clearing a pose. With nine stages per wing, eight are
    /// invisible at any moment, and hidden nodes are skipped outright.
    func show(_ alpha: CGFloat) {
        self.alpha = alpha
        isHidden = alpha <= 0.004
    }
}

// MARK: - Continuous wingbeat

extension WingRig {
    /// The stroke shape: a brief dwell at the top, a fast eased downstroke finishing
    /// at `downstrokeFraction`, then a slower recovery over the rest of the cycle.
    /// Returns 0 at the top of the stroke and 1 at the bottom.
    static func strokeCurve(_ phase: Double, flap: ToasterDesign.Flap) -> Double {
        func easeInOutCubic(_ x: Double) -> Double {
            x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
        }
        let p = phase - floor(phase)
        let hold = flap.topHoldFraction ?? 0
        let downEnd = flap.downstrokeFraction
        if p < hold { return 0 }
        if p < downEnd { return easeInOutCubic((p - hold) / max(0.0001, downEnd - hold)) }
        return 1 - easeInOutCubic((p - downEnd) / max(0.0001, 1 - downEnd))
    }

    /// Drives the rig from a phase. Nothing is keyframed and nothing is swapped: the
    /// root angle is a continuous function of phase, and each layer trails it by an
    /// amount proportional to how fast the root is currently turning — so the
    /// feathers whip on the power stroke and settle on the recovery, with no stepping
    /// at any frame rate.
    func applyContinuous(phase: Double, flap: ToasterDesign.Flap) {
        guard let rootNode else {
            // Not a rigged wing; fall back to the posed path.
            apply(phase: phase, fallback: [flap.topAngleDeg, flap.bottomAngleDeg])
            return
        }
        let p = phase + phaseTrail
        let span = flap.bottomAngleDeg - flap.topAngleDeg
        let stroke = WingRig.strokeCurve(p, flap: flap)
        let angle = flap.topAngleDeg + span * CGFloat(stroke)

        // Angular velocity by finite difference on the curve itself, so it stays
        // correct whatever the frame rate and however many frames get dropped.
        let step = 0.004
        let ahead = flap.topAngleDeg + span * CGFloat(WingRig.strokeCurve(p + step, flap: flap))
        let omega = (ahead - angle) / CGFloat(step) * (flap.velocityGain ?? 1) / 360

        // Compression peaks mid-stroke, where the wing is working hardest.
        let compression = CGFloat(max(0, sin(.pi * min(1, stroke))))

        // SVG rotates clockwise about a downward y; SpriteKit anticlockwise about an
        // upward one, so every authored angle changes sign on the way in.
        rootNode.zRotation = -(angle + trim) * .pi / 180

        for layer in layers {
            layer.pivot.zRotation = omega * layer.spec.lag * .pi / 180
            layer.sprite.yScale = 1 - compression * layer.spec.compress
            layer.sprite.xScale = 1 - compression * (layer.spec.compressX ?? 0)
            // Undersides ride the stroke rather than the clock: they appear only while
            // the wing is driving down and turned over.
            if let peak = layer.spec.alphaPeak {
                layer.sprite.alpha = peak * compression
            }
        }
    }

    /// How far this wing trails the other, as a fraction of a cycle.
    private var phaseTrail: Double { phaseOffset }
}
