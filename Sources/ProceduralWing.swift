import AppKit
import SpriteKit
import simd

/// One wing, played back from a frame atlas baked off the rig at first use.
///
/// The wing used to be drawn live as a stack of `SKShapeNode`s. That class re-tessellates
/// on the CPU every time its path is assigned, so the cost scaled with detail and with
/// the number of toasters at once — which put a hard ceiling on the artwork. Gradients,
/// per-feather shading and a drop shadow all cost nothing here, because they are paid
/// once at load: `WingSkin` paints into a `CGContext`, the frames are packed into one
/// texture, and the beat becomes a texture swap.
///
/// The cost is that the beat is quantised, and that cost is real — see
/// `WingAtlas.frameCount(for:)` for how the frame grid is aligned to the display's.
final class ProceduralWing: SKNode {
    private let sprite: SKSpriteNode
    private let atlas: WingAtlas
    private let phaseOffset: Double

    init(resolved: ResolvedWing, far: Bool, haze: CGFloat) {
        atlas = WingAtlas.shared(beat: resolved.beat, chain: resolved.chain,
                                 view: resolved.view, skin: resolved.skin, far: far)
        phaseOffset = resolved.phaseOffset
        // Sized in rig units, so the sprite occupies exactly the space the shape nodes
        // used to and `attachToBody` keeps its meaning. Every cell is the same size, but
        // each frame is centred on its *own* pose, so `update` moves the sprite to that
        // frame's centre — see `WingAtlas.bake`.
        sprite = SKSpriteNode(texture: atlas.frames.first, size: atlas.cell)
        // Distance darkens the wing toward the sky; it does not make it see-through.
        //
        // The wing used to be hazed with node alpha, which was the only option when it was
        // a stack of shape nodes with no texture to tint. Now that it is a sprite that
        // reads as a bug: a distant wing goes translucent and the stars, the chassis and
        // the wing's own spar show through the plumage. Tinting matches how the body and
        // the toast take haze.
        sprite.color = .black
        sprite.colorBlendFactor = min(0.8, haze)

        super.init()
        setScale(resolved.scale)
        addChild(sprite)
        update(cycleFraction: 0)
    }

    required init?(coder: NSCoder) { nil }

    /// Frames in one beat. A toaster's random phase offset is snapped to this grid — see
    /// `update(cycleFraction:)`.
    var frameCount: Int { atlas.frames.count }

    /// Shows the frame *nearest* this point in the beat.
    ///
    /// Nearest, not floor. The atlas holds one frame per display refresh, so the clock
    /// arrives at whole frame numbers give or take the frame-to-frame jitter in
    /// SpriteKit's timestamps. Truncating puts every one of those on a knife edge: 6.999
    /// shows frame 6 again and 7.001 shows frame 7, so a wing aligned to the grid stutters
    /// *because* it is aligned. Rounding puts the grid points in the middle of each
    /// frame's slot, with half a refresh of slack either side — provided the caller's
    /// phase offset is itself a whole number of frames, which `Toaster` ensures.
    func update(cycleFraction: Double) {
        guard !atlas.frames.isEmpty else { return }
        let count = atlas.frames.count
        let f = cycleFraction + phaseOffset
        let wrapped = f - floor(f)
        let index = Int((wrapped * Double(count)).rounded()) % count
        sprite.texture = atlas.frames[index]
        sprite.position = atlas.centres[index]
    }
}

/// One wing's beat, baked to textures and shared by every toaster that asks for the same
/// rig.
///
/// Shared rather than per-toaster deliberately: System Settings builds and discards
/// screensaver views constantly to draw its picker thumbnail, so anything baked per
/// instance is re-baked on every one of those. The cache is keyed on the rig's own
/// numbers, so two designs with different wings still get their own atlas.
final class WingAtlas {
    /// Frames per beat — **one per display refresh**, derived from the cycle length.
    ///
    /// Not a smoothness dial. What makes a baked flap look choppy is not how many frames
    /// there are, it is the ratio between the frame interval and the refresh interval. At
    /// 48 frames over a 620 ms cycle the frames are 12.9 ms apart and the display refreshes
    /// every 16.7 ms, so each refresh advances the pose by one atlas step or by two,
    /// alternating irregularly — the wing appears to speed up and slow down twofold from
    /// frame to frame. Adding frames does not fix that; it was still visible at 48.
    ///
    /// Landing exactly one frame per refresh makes the advance even, which is what reads as
    /// smooth. It also holds on a 120 Hz display, where each frame simply shows for two
    /// refreshes. Keep `cycleMs` a whole number of sixtieths of a second — 400, 450, 500 —
    /// or the alignment is only approximate.
    ///
    /// Alignment is necessary and not sufficient: the frame must also be *picked* by
    /// rounding, from a clock that does not restart each beat. See
    /// `ProceduralWing.update(cycleFraction:)` and `Toaster.startWingbeat`.
    static func frameCount(for period: TimeInterval) -> Int {
        max(8, min(120, Int((period * 60).rounded())))
    }

    /// Texture pixels per projected rig unit.
    ///
    /// Derived, not guessed. The near wing's cell measures about 406 units across; at
    /// the manifest's wing scale of 1.15, `Toaster.canvasToPoints` of 0.22 and the scene's
    /// deepest depth scale of 1.26, that is 129 pt on screen, or 259 px on Retina — 0.64 px
    /// per unit. 0.68 leaves a little margin without paying for it on every frame.
    ///
    /// The art sheet renders toasters larger than the scene ever does and will be a little
    /// soft. That is the right trade: artwork is judged through `./wingsheet.sh`, which
    /// paints `WingSkin` directly at whatever size it likes and never touches this.
    static let pixelsPerUnit: CGFloat = 0.68

    let frames: [SKTexture]
    /// Where each frame's cell centre sits relative to the shoulder socket, in projected
    /// rig units. The sprite is moved here as the texture changes.
    let centres: [CGPoint]
    /// One size for every cell, in projected rig units.
    let cell: CGSize

    private init(frames: [SKTexture], centres: [CGPoint], cell: CGSize) {
        self.frames = frames
        self.centres = centres
        self.cell = cell
    }

    private struct Key: Hashable {
        let beat: WingBeat
        let chain: WingChain
        let view: WingView
        let mirrored: Bool
        let shoulderOffset: Double
        let dihedralBias: Double
        let far: Bool
    }

    private static var cache: [Key: WingAtlas] = [:]
    private static let lock = NSLock()

    static func shared(beat: WingBeat, chain: WingChain, view: WingView,
                       skin: WingSkin, far: Bool) -> WingAtlas {
        let key = Key(beat: beat, chain: chain, view: view, mirrored: skin.mirrored,
                      shoulderOffset: skin.shoulderOffset,
                      dihedralBias: skin.dihedralBias, far: far)
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[key] { return hit }
        let baked = bake(beat: beat, skin: skin)
        cache[key] = baked
        return baked
    }

    /// Every frame drawn into one image, then handed out as sub-textures.
    ///
    /// One parent texture rather than one per frame so SpriteKit can batch: a full sky is
    /// 18 toasters with two wings each, and 48 draw calls that could have been one is the
    /// sort of thing that only shows up on the slowest machine anyone runs this on.
    ///
    /// **Each frame is a short exposure, not an instant** — the average of several
    /// sub-poses across `shutter` of the frame interval. The near wing crosses the line
    /// of sight at mid-stroke, where it is moving fastest, and a single sharp pose there
    /// is a thin blade for a frame or two. Averaged over the shutter it is a soft swept
    /// fan, which is what a camera records and why film of a bird never shows the blade.
    /// It costs nothing at run time; the whole price is paid here.
    ///
    /// **Cells are sized to the largest single pose, not to the whole beat's envelope.**
    /// The wing swings through a wide arc, so the union of every pose is roughly twice the
    /// area any one of them occupies, and a cell that size is mostly empty pixels — paid
    /// for once per frame. Sizing to the biggest pose and recording where each frame's
    /// centre sits instead is what made doubling the frame count free.
    private static func bake(beat: WingBeat, skin: WingSkin) -> WingAtlas {
        let started = Date()
        let count = frameCount(for: beat.period)
        func pose(_ fraction: Double) -> WingBeat.Pose {
            beat.pose(atPhase: beat.phase(atCycleFraction: CGFloat(fraction)))
        }
        // Each frame is an exposure, not an instant: the sub-poses it averages.
        let exposures: [[WingBeat.Pose]] = (0..<count).map { i in
            let centre = Double(i) / Double(count)
            let open = shutter / Double(count)
            let samples = sampleCount(pose(centre - open / 2), pose(centre + open / 2),
                                      chain: skin.chain)
            return (0..<samples).map { k in
                pose(centre + ((Double(k) + 0.5) / Double(samples) - 0.5) * open)
            }
        }
        let extents = exposures.map { skin.bounds(over: $0) }
        let widest = extents.map(\.width).max() ?? 0
        let tallest = extents.map(\.height).max() ?? 0
        guard widest > 1, tallest > 1 else {
            return WingAtlas(frames: [], centres: [], cell: .zero)
        }
        let cellUnits = CGSize(width: widest, height: tallest)

        // A gutter of transparent pixels between cells. Without it linear filtering samples
        // across the seam and each frame picks up a smear of its neighbour along its edges.
        let gutter = 4
        let innerW = Int((cellUnits.width * pixelsPerUnit).rounded(.up))
        let innerH = Int((cellUnits.height * pixelsPerUnit).rounded(.up))
        let cellW = innerW + gutter * 2, cellH = innerH + gutter * 2
        let columns = 8
        let rows = Int((Double(count) / Double(columns)).rounded(.up))
        let sheetW = cellW * columns, sheetH = cellH * rows

        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            return WingAtlas(frames: [], centres: [], cell: .zero)
        }
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        // One cell-sized scratch context, reused for every sub-pose, and the sheet as raw
        // bytes. The average is taken by hand rather than by drawing each sub-pose at
        // 1/N alpha: eight 8-bit layers each rounded on their own lose a visible amount
        // of white, and the wing is white.
        var scratch = [UInt8](repeating: 0, count: cellW * cellH * 4)
        var sum = [UInt32](repeating: 0, count: cellW * cellH * 4)
        var sheet = [UInt8](repeating: 0, count: sheetW * sheetH * 4)

        var rects: [CGRect] = []
        var centres: [CGPoint] = []
        for (i, exposure) in exposures.enumerated() {
            // This exposure, centred in a cell of the common size.
            let extent = extents[i]
            let centre = CGPoint(x: extent.midX, y: extent.midY)
            let originUnits = CGPoint(x: centre.x - cellUnits.width / 2,
                                      y: centre.y - cellUnits.height / 2)

            for index in sum.indices { sum[index] = 0 }
            for subPose in exposure {
                scratch.withUnsafeMutableBytes { raw in
                    guard let ctx = CGContext(data: raw.baseAddress, width: cellW, height: cellH,
                                              bitsPerComponent: 8, bytesPerRow: cellW * 4,
                                              space: space, bitmapInfo: bitmapInfo) else { return }
                    ctx.clear(CGRect(x: 0, y: 0, width: cellW, height: cellH))
                    ctx.setShouldAntialias(true)
                    ctx.setAllowsAntialiasing(true)
                    ctx.interpolationQuality = .high
                    ctx.translateBy(x: CGFloat(gutter), y: CGFloat(gutter))
                    ctx.scaleBy(x: pixelsPerUnit, y: pixelsPerUnit)
                    ctx.translateBy(x: -originUnits.x, y: -originUnits.y)
                    skin.draw(subPose, into: ctx)
                }
                for index in sum.indices { sum[index] += UInt32(scratch[index]) }
            }

            // Bitmap memory runs top row first, and so does the sheet, so a cell copies
            // across row for row. Only the texture rect below has to think bottom-up.
            let samples = UInt32(exposure.count)
            let column = i % columns, row = i / columns
            for y in 0..<cellH {
                let from = y * cellW * 4
                let to = ((row * cellH + y) * sheetW + column * cellW) * 4
                for x in 0..<(cellW * 4) {
                    sheet[to + x] = UInt8((sum[from + x] + samples / 2) / samples)
                }
            }

            let left = column * cellW + gutter
            let bottomFromTop = row * cellH + gutter + innerH
            rects.append(CGRect(x: CGFloat(left) / CGFloat(sheetW),
                                y: 1 - CGFloat(bottomFromTop) / CGFloat(sheetH),
                                width: cellUnits.width * pixelsPerUnit / CGFloat(sheetW),
                                height: cellUnits.height * pixelsPerUnit / CGFloat(sheetH)))
            centres.append(centre)
        }

        guard let provider = CGDataProvider(data: Data(sheet) as CFData),
              let image = CGImage(width: sheetW, height: sheetH, bitsPerComponent: 8,
                                  bitsPerPixel: 32, bytesPerRow: sheetW * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                                  provider: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent) else {
            return WingAtlas(frames: [], centres: [], cell: .zero)
        }

        // Development only: the atlas is the one piece of wing artwork `wingsheet.sh`
        // cannot show, because the sheet draws `WingSkin` directly and the blur exists
        // only here. `SKYTOAST_DUMP_ATLAS=/some/dir ./preview.sh --snapshot x.png`.
        if let directory = ProcessInfo.processInfo.environment["SKYTOAST_DUMP_ATLAS"],
           let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            let name = "wing-atlas-\(skin.far ? "far" : "near").png"
            try? data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
            let draws = exposures.reduce(0) { $0 + $1.count }
            NSLog("SkyToast: baked %@ — %d frames, %d draws, %dx%d, %.0f ms", name, count, draws,
                  sheetW, sheetH, -started.timeIntervalSinceNow * 1000)
        }

        let parent = SKTexture(cgImage: image)
        parent.filteringMode = .linear
        let frames = rects.map { rect -> SKTexture in
            let texture = SKTexture(rect: rect, in: parent)
            texture.filteringMode = .linear
            return texture
        }
        return WingAtlas(frames: frames, centres: centres, cell: cellUnits)
    }

    /// How long each frame's exposure is, as a fraction of the frame interval. 0.5 is the
    /// 180-degree shutter film uses: enough that fast motion smears, short enough that
    /// consecutive frames do not overlap into mush. 0 turns the blur off.
    static let shutter: Double = 0.5

    /// Sub-poses to average for one frame, from how far the wing travels while the
    /// shutter is open.
    ///
    /// Adaptive because the cost is real — every sub-pose is a full paint of the wing, at
    /// first use, on the main thread — and most of the beat does not need it. Near the
    /// reversals the wing moves a pixel or two per frame and one sample is exact. At the
    /// crossing it moves many, and too few samples there is worse than none: the inked
    /// outlines land as separate ghosts instead of a smear. A pixel and a half between
    /// samples is where the outline's own width covers the gap; at two and a half the
    /// feather tips came out as a visible staircase.
    private static func sampleCount(_ open: WingBeat.Pose, _ close: WingBeat.Pose,
                                    chain: WingChain) -> Int {
        guard shutter > 0 else { return 1 }
        func farthest(_ pose: WingBeat.Pose) -> [SIMD3<Double>] {
            let solution = chain.solve(for: pose)
            let primaries = chain.primaries(for: pose, from: solution)
            return [solution.joints[2], solution.joints[3]] + primaries.map(\.tip)
        }
        // Body-space travel, so an upper bound on what any projection shows.
        let travel = zip(farthest(open), farthest(close)).map { simd_distance($0, $1) }.max() ?? 0
        let pixels = travel * Double(pixelsPerUnit)
        return max(1, min(16, Int((pixels / 1.5).rounded(.up))))
    }
}
