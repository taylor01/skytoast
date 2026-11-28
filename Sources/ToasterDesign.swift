import AppKit
import SpriteKit

/// A toaster design loaded from a JSON manifest: which images to use, where the
/// wings hinge, where they attach, and the keyframes of one wingbeat.
///
/// Designs are discovered at runtime rather than hard-coded, so adding a toaster is
/// a matter of dropping a folder into `Assets/` with a `toaster.json` and its images
/// — no code change. A design that fails to load is skipped with a log line rather
/// than taking the screensaver down with it.
///
/// Manifest coordinates are in the authoring canvas with a **top-left** origin;
/// SpriteKit's is bottom-left, so every y is flipped on the way in.
struct ToasterDesign: Decodable {
    struct Canvas: Decodable {
        let width: CGFloat
        let height: CGFloat
    }

    struct Body: Decodable {
        let src: String
        let position: [CGFloat]
        let pivot: [CGFloat]
    }

    /// One key of a posed wingbeat: at time `t` through the cycle the wing is in
    /// shape `pose`, rotated to `angleDeg`.
    struct WingKey: Decodable {
        let t: Double
        let pose: String
        let angleDeg: CGFloat
        /// Vertical foreshortening at this key. A wing sweeping down tips away from
        /// the viewer and reads shorter; holding it rigid makes the beat look flat.
        let squash: CGFloat?
    }

    /// One transformable layer of a continuously rigged wing: a group lifted out of
    /// the source SVG, with the pivot it rotates about and how much it trails the root.
    struct RigLayer: Decodable {
        let src: String
        /// In authoring viewBox units, the same frame every layer was rendered on.
        let pivot: [CGFloat]
        /// Degrees of lag per unit of root angular velocity. Primaries trail most.
        let lag: CGFloat
        /// Vertical compression at peak power stroke, as a fraction removed.
        let compress: CGFloat
        /// Horizontal foreshortening at peak stroke. Primaries shorten as well as
        /// flatten when the wing turns edge-on.
        let compressX: CGFloat?
        /// Underside overlays are invisible at rest and fade in as the stroke drives
        /// down, which is what shows the wing turning over.
        let alphaPeak: CGFloat?
    }

    /// A wing whose parts move continuously, rather than one that swaps whole poses.
    struct Rig: Decodable {
        /// Bottom to top; the source SVG's own group order.
        let layers: [RigLayer]
        /// The root's rotation centre, in viewBox units.
        let rootPivot: [CGFloat]
        /// The padded frame all layers were rasterised on: x, y, width, height in
        /// viewBox units. Every layer shares it, which is what keeps their pivots
        /// aligned; cropping them separately would pull the wing apart at the root.
        let assetViewBox: [CGFloat]
    }

    /// A wing generated from the joint rig instead of loaded as artwork.
    struct Procedural: Decodable {
        let attachToBody: [CGFloat]
        let scale: CGFloat
        let mirrored: Bool?
        let phaseOffset: Double?
        /// Viewing angles. Default to the toaster body's own three-quarter view, so
        /// the wing shares its space rather than being posed to resemble it.
        let yaw: Double?
        let pitch: Double?
        let upperArm: Double?
        let forearm: Double?
        let hand: Double?
        /// Half the gap between the shoulder sockets, in body units. Applied in body
        /// space and then projected, so the two shoulders separate the way the view
        /// says they should rather than by an eyeballed 2D offset.
        let bodyHalfWidth: Double?
        let dihedralBias: Double?
        /// Wing planform, as multipliers on the rig's default bird plumage. A bird's
        /// wing is high-aspect — long span, shallow chord — and at this viewpoint it
        /// foreshortens into a blade whatever the mount angle, because there is little
        /// area there to begin with. Deepening the chord and shortening the span is
        /// what turns it into a wing you can read at flight size.
        let chordScale: Double?
        let featherWidth: Double?
        /// In-plane rotation of the finished wing, radians counter-clockwise. The rig's
        /// own axes are set by the projection, which cannot be turned freely without
        /// changing how the pair foreshortens; this turns the assembled wing on screen
        /// instead, to sit it against a chassis drawn at its own angle.
        let mountRotation: Double?
        /// Bone angles and stroke timing; falls back to the rig's defaults.
        let dihedralMin: CGFloat?, dihedralMax: CGFloat?
        let sweepMin: CGFloat?, sweepMax: CGFloat?
        let downstrokeFraction: CGFloat?
    }

    struct Wing: Decodable {
        /// A single shape, rotated through the beat. Mutually exclusive with `poses`.
        let src: String?
        /// Named shapes crossfaded through the beat, e.g. up / neutral / down. A
        /// rigid rotation cannot show a wing folding; separate shapes can.
        let poses: [String: String]?
        /// Keys for the posed form. Ignored when the wing has a single `src`, which
        /// follows the design-level `wingAnglesDeg` track instead.
        let keys: [WingKey]?

        let hingeInAsset: [CGFloat]?
        let attachToBody: [CGFloat]?
        /// Asset pixels to canvas units, so wing art drawn at any resolution can be
        /// dropped in without redrawing it to match the body.
        let scale: CGFloat?
        /// Fraction of the beat this wing lags the cycle by.
        let phase: Double?
        /// Constant angle added on top of the beat. A phase offset alone barely
        /// separates the pair near the ends of the stroke, where the track is
        /// slowest, so the two wings read as one thick wing without this.
        let angleOffsetDeg: CGFloat?
        /// Fraction of each posed segment spent crossfading, 0 = hard cut. Both
        /// shapes are partly visible mid-blend, so a wide window ghosts; too narrow
        /// and the shape change pops.
        let poseBlend: Double?
        /// Continuous rig. Takes precedence over `src` and `poses` when present.
        let rig: Rig?
        /// Joint-driven wing. Takes precedence over everything else when present.
        let procedural: Procedural?
        /// Fraction of a cycle this wing trails the other by.
        let timingOffset: Double?

        /// Every image this wing needs, in a stable order. A procedural wing needs none.
        var sources: [String] {
            if procedural != nil { return [] }
            if let rig { return rig.layers.map(\.src) }
            if let poses { return poses.keys.sorted().map { poses[$0]! } }
            return src.map { [$0] } ?? []
        }
    }

    struct Wings: Decodable {
        let near: Wing
        let far: Wing
    }

    struct Shadow: Decodable {
        let src: String
        let position: [CGFloat]
        let scale: [CGFloat]?
        let opacity: CGFloat?
    }

    /// A continuous wingbeat: one eased sweep between two angles, with a fast power
    /// stroke and a slower recovery. Replaces the keyframe tracks when present.
    struct Flap: Decodable {
        let cycleMs: Double
        let topAngleDeg: CGFloat
        let bottomAngleDeg: CGFloat
        /// Phase at which the downstroke completes. Everything after is recovery.
        let downstrokeFraction: Double
        /// A brief dwell at the top of the stroke; none at the bottom.
        let topHoldFraction: Double?
        /// Scales measured angular velocity into feather lag degrees.
        let velocityGain: CGFloat?
        let bobPx: CGFloat?
        let pitchDeg: CGFloat?
    }

    struct Animation: Decodable {
        let durationMs: Double
        let wingAnglesDeg: [CGFloat]
        let bobPx: [CGFloat]
        let pitchDeg: [CGFloat]
    }

    let schemaVersion: Int
    let name: String
    let canvas: Canvas
    let body: Body
    let wings: Wings
    let shadow: Shadow?
    let animation: Animation?
    let flap: Flap?

    /// `directory` is filled in after decoding, so it must be kept out of the keys
    /// the synthesised decoder would otherwise demand from the JSON.
    private enum CodingKeys: String, CodingKey {
        case schemaVersion, name, canvas, body, wings, shadow, animation, flap
    }

    // MARK: - Loading

    /// Textures, keyed by absolute path, shared across every toaster on screen.
    private static var textureCache: [String: SKTexture] = [:]

    private(set) var directory: URL = URL(fileURLWithPath: "/")

    func texture(_ name: String) -> SKTexture? {
        let url = directory.appendingPathComponent(name)
        if let cached = ToasterDesign.textureCache[url.path] { return cached }
        guard let image = NSImage(contentsOf: url) else {
            NSLog("SkyToast: missing image %@", url.path)
            return nil
        }
        let texture = SKTexture(image: image)
        texture.filteringMode = .linear
        ToasterDesign.textureCache[url.path] = texture
        return texture
    }

    /// Every design found in the asset root, in a stable order. Empty if the assets
    /// are missing entirely, which the caller must cope with.
    static func discoverAll() -> [ToasterDesign] {
        guard let root = assetRoot() else {
            NSLog("SkyToast: no Assets directory found")
            return []
        }
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil)) ?? []

        return folders.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { folder -> ToasterDesign? in
                let manifest = folder.appendingPathComponent("toaster.json")
                guard FileManager.default.fileExists(atPath: manifest.path) else { return nil }
                do {
                    var design = try JSONDecoder().decode(
                        ToasterDesign.self, from: Data(contentsOf: manifest))
                    design.directory = folder
                    try design.validate()
                    return design
                } catch {
                    NSLog("SkyToast: skipping %@ — %@",
                          folder.lastPathComponent, String(describing: error))
                    return nil
                }
            }
    }

    /// The bundle's Resources when installed as a `.saver`; the working tree when
    /// running from the preview harness.
    private static func assetRoot() -> URL? {
        let candidates = [
            Bundle(for: SkyToastView.self).resourceURL?.appendingPathComponent("Assets"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Assets"),
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Assets"),
        ]
        return candidates.compactMap { $0 }.first {
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDirectory)
                && isDirectory.boolValue
        }
    }

    struct InvalidDesign: Error, CustomStringConvertible {
        let description: String
    }

    private func validate() throws {
        func require(_ condition: Bool, _ message: @autoclosure () -> String) throws {
            if !condition { throw InvalidDesign(description: message()) }
        }
        try require(schemaVersion == 1, "unsupported schemaVersion \(schemaVersion)")
        try require(canvas.width > 0 && canvas.height > 0, "canvas has no size")
        try require(body.position.count == 2 && body.pivot.count == 2, "body needs 2-element points")
        for (label, wing) in [("near", wings.near), ("far", wings.far)]
        where wing.procedural == nil {
            try require(wing.hingeInAsset?.count == 2 && wing.attachToBody?.count == 2,
                        "\(label) wing needs 2-element points")
        }
        try require(animation != nil || flap != nil, "design has neither animation nor flap")
        if let flap {
            try require(flap.cycleMs > 0, "flap cycle must be positive")
            try require(flap.downstrokeFraction > 0 && flap.downstrokeFraction < 1,
                        "downstrokeFraction must be between 0 and 1")
        }
        if let animation {
            try require(animation.durationMs > 0, "animation duration must be positive")
            try require(animation.bobPx.count == animation.pitchDeg.count,
                        "bob and pitch tracks differ in length")
            // `wingAnglesDeg` only matters for wings without their own keys; a fully
            // posed design leaves it a stub.
            let posed = wings.near.keys != nil && wings.far.keys != nil
            let rigged = wings.near.rig != nil && wings.far.rig != nil
            if !posed && !rigged {
                try require(!animation.wingAnglesDeg.isEmpty,
                            "a wing has no keys and there is no wingAnglesDeg track")
            }
        }
        for (label, wing) in [("near", wings.near), ("far", wings.far)] {
            if let rig = wing.rig {
                try require(!rig.layers.isEmpty, "\(label) wing rig has no layers")
                try require(rig.rootPivot.count == 2 && rig.assetViewBox.count == 4,
                            "\(label) wing rig needs rootPivot[2] and assetViewBox[4]")
                for layer in rig.layers {
                    try require(layer.pivot.count == 2,
                                "\(label) layer \(layer.src) needs a 2-element pivot")
                }
            }
        }
        for (label, wing) in [("near", wings.near), ("far", wings.far)] {
            if let p = wing.procedural {
                try require(p.attachToBody.count == 2, "\(label) procedural wing needs a 2-element attach")
                continue
            }
            try require(!wing.sources.isEmpty, "\(label) wing has neither src nor poses")
            if let keys = wing.keys, let poses = wing.poses {
                try require(keys.count >= 2, "\(label) wing needs at least 2 keys")
                for key in keys {
                    try require(poses[key.pose] != nil,
                                "\(label) wing key references unknown pose '\(key.pose)'")
                }
            }
        }
        for name in [body.src] + wings.near.sources + wings.far.sources {
            try require(FileManager.default.fileExists(
                atPath: directory.appendingPathComponent(name).path), "missing image \(name)")
        }
    }
}

/// What a manifest's `procedural` block resolves to.
///
/// Held in one place because the screensaver and the art-sheet tools have to build the
/// *identical* rig from it. Two copies of this mapping is how a sheet ends up showing a
/// wing the screensaver never draws, and the sheet is the only way the artwork gets
/// looked at, so the drift is silent in the direction that matters.
struct ResolvedWing {
    let beat: WingBeat
    let chain: WingChain
    let view: WingView
    let skin: WingSkin
    let scale: CGFloat
    let phaseOffset: Double
    let mountRotation: CGFloat
}

extension ToasterDesign {
    func resolveWing(_ spec: Procedural, far: Bool) -> ResolvedWing {
        var beat = WingBeat()
        if let flap {
            beat.period = flap.cycleMs / 1000
            beat.downstrokeFraction = flap.downstrokeFraction
        }
        beat.dihedralMin = spec.dihedralMin ?? beat.dihedralMin
        beat.dihedralMax = spec.dihedralMax ?? beat.dihedralMax
        beat.sweepMin = spec.sweepMin ?? beat.sweepMin
        beat.sweepMax = spec.sweepMax ?? beat.sweepMax
        beat.downstrokeFraction = spec.downstrokeFraction ?? beat.downstrokeFraction

        var chain = WingChain()
        chain.upperArm = spec.upperArm ?? chain.upperArm
        chain.forearm = spec.forearm ?? chain.forearm
        chain.hand = spec.hand ?? chain.hand

        let chord = spec.chordScale ?? 1, quill = spec.featherWidth ?? 1
        if chord != 1 || quill != 1 {
            for plumage in [\WingChain.primaryPlumage, \WingChain.secondaryPlumage] {
                chain[keyPath: plumage].innerLength *= chord
                chain[keyPath: plumage].outerLength *= chord
                chain[keyPath: plumage].halfWidth *= quill
            }
        }

        let yaw = spec.yaw ?? 0.42
        // Which body half faces the eye is a fact about the view, not a choice, so derive
        // it rather than trusting the manifest. A point's depth is `x·sin(yaw) + y·cos(yaw)`
        // and larger depth is further away, so the half nearer the eye is whichever has
        // `x·sin(yaw)` negative. Hand-setting this silently put the *far* geometry on the
        // wing drawn in front — it kept its mirrored normal and fore/aft sense, so it
        // flapped backwards.
        let frontIsMirrored = sin(yaw) > 0
        let view = WingView(yaw: yaw, pitch: spec.pitch ?? 0.52)
        let skin = WingSkin(chain: chain, view: view,
                            mirrored: far ? !frontIsMirrored : frontIsMirrored,
                            shoulderOffset: spec.bodyHalfWidth ?? 0,
                            dihedralBias: spec.dihedralBias ?? 0,
                            far: far)

        return ResolvedWing(beat: beat, chain: chain, view: view, skin: skin,
                            scale: spec.scale, phaseOffset: spec.phaseOffset ?? 0,
                            mountRotation: CGFloat(spec.mountRotation ?? 0))
    }
}

/// Samples a looping keyframe track with Catmull-Rom interpolation, so the wingbeat
/// eases through the keys instead of stepping between them.
func sampleCyclic(_ keys: [CGFloat], at phase: Double) -> CGFloat {
    guard keys.count > 1 else { return keys.first ?? 0 }
    let count = keys.count
    let wrapped = phase - floor(phase)
    let position = wrapped * Double(count)
    let index = Int(floor(position)) % count
    let t = CGFloat(position - floor(position))

    let p0 = keys[(index - 1 + count) % count]
    let p1 = keys[index]
    let p2 = keys[(index + 1) % count]
    let p3 = keys[(index + 2) % count]

    return 0.5 * ((2 * p1)
                  + (-p0 + p2) * t
                  + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                  + (-p0 + 3 * p1 - 3 * p2 + p3) * t * t * t)
}
