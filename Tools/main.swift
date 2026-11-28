import AppKit
import Metal
import QuartzCore
import SpriteKit

// Development harness: runs SkyToastScene in a plain window so the artwork can be
// checked without installing the .saver and triggering a real screensaver.
//
//   ./preview.sh                          -> interactive window
//   ./preview.sh --snapshot out.png       -> render, capture a PNG, exit
//   ./preview.sh --artsheet out.png       -> the static line-up, to a PNG
//
// Capture modes never build a window: they go through `renderOffscreen`, which uses
// SKRenderer and needs no Screen Recording permission and no window server. For the wing
// artwork specifically use ./wingsheet.sh instead — it skips SpriteKit altogether and is
// an order of magnitude quicker to iterate against.

private func stringArgument(_ flag: String) -> String? {
    guard let i = CommandLine.arguments.firstIndex(of: flag),
          i + 1 < CommandLine.arguments.count else { return nil }
    return CommandLine.arguments[i + 1]
}

let snapshotPath = stringArgument("--snapshot")
let snapshotDelay = TimeInterval(stringArgument("--delay") ?? "") ?? 3
let wantsArtSheet = CommandLine.arguments.contains("--artsheet")
let artSheetPath = stringArgument("--artsheet")
let designFilter = stringArgument("--design")
let posePath = stringArgument("--wingposes")

/// The five poses the review asks to be judged on, at the three sizes it names.
/// Fractions are solved from the beat rather than guessed, so the labels stay honest
/// if the stroke timing is retuned.
func buildPoseSheet(size: CGSize) -> SKScene {
    let scene = SKScene(size: size)
    scene.scaleMode = .resizeFill
    scene.backgroundColor = SkyToastScene.skyColor
    let sky = SKSpriteNode(color: SkyToastScene.skyColor, size: size)
    sky.position = CGPoint(x: size.width / 2, y: size.height / 2)
    sky.zPosition = -100
    scene.addChild(sky)

    let beat = WingBeat()
    /// Cycle fraction whose dihedral is closest to `target`, searching the requested
    /// half of the stroke.
    func fraction(dihedral target: CGFloat, onUpstroke: Bool) -> Double {
        var best = 0.0, bestError = Double.greatestFiniteMagnitude
        for i in 0...400 {
            let f = Double(i) / 400
            let phase = beat.phase(atCycleFraction: CGFloat(f))
            if (phase >= .pi) != onUpstroke { continue }
            let error = abs(Double(beat.pose(atPhase: phase).dihedral - target))
            if error < bestError { bestError = error; best = f }
        }
        return best
    }
    let hi = beat.dihedralMax, lo = beat.dihedralMin
    let poses: [(String, Double)] = [
        ("Full Up", 0.0),
        ("Half Down", fraction(dihedral: hi / 2, onUpstroke: false)),
        ("Neutral", fraction(dihedral: 0, onUpstroke: false)),
        ("Full Down", fraction(dihedral: lo, onUpstroke: false)),
        ("Half Up", fraction(dihedral: lo / 2, onUpstroke: true)),
    ]

    guard let design = ToasterDesign.discoverAll()
        .first(where: { designFilter == nil || $0.name.lowercased().contains(designFilter!.lowercased()) })
        ?? ToasterDesign.discoverAll().first else { return scene }

    // Toaster body is ~123 pt at scale 1, so these scales put the whole sprite at the
    // requested pixel sizes.
    let sizes: [(String, CGFloat)] = [("256 px", 256 / 123.0), ("128 px", 128 / 123.0),
                                      ("64 px", 64 / 123.0)]
    for (row, (sizeLabel, factor)) in sizes.enumerated() {
        let y = size.height - 150 - CGFloat(row) * 200
        let tag = SKLabelNode(fontNamed: "Menlo")
        tag.text = sizeLabel
        tag.fontSize = 15
        tag.fontColor = .gray
        tag.horizontalAlignmentMode = .left
        tag.position = CGPoint(x: 30, y: y)
        scene.addChild(tag)

        for (column, (name, f)) in poses.enumerated() {
            guard let toaster = Toaster(design: design, scaleFactor: factor,
                                        haze: 0, facing: 1) else { continue }
            toaster.poseForArtSheet(phase: f)
            toaster.position = CGPoint(x: 230 + CGFloat(column) * 250, y: y)
            scene.addChild(toaster)
            if row == 0 {
                let label = SKLabelNode(fontNamed: "Menlo")
                label.text = name
                label.fontSize = 15
                label.fontColor = .lightGray
                label.position = CGPoint(x: 230 + CGFloat(column) * 250, y: size.height - 60)
                scene.addChild(label)
            }
        }
    }
    return scene
}

/// A static line-up of the sprites at large scale, for checking the artwork itself
/// rather than the motion. Far quicker to iterate against than squinting at a field.
func buildArtSheet(size: CGSize) -> SKScene {
    let scene = SKScene(size: size)
    scene.scaleMode = .resizeFill
    scene.backgroundColor = SkyToastScene.skyColor
    let sky = SKSpriteNode(color: SkyToastScene.skyColor, size: size)
    sky.position = CGPoint(x: size.width / 2, y: size.height / 2)
    sky.zPosition = -100
    scene.addChild(sky)

    func place(_ node: SKNode, _ x: CGFloat, _ y: CGFloat, _ scale: CGFloat) {
        node.position = CGPoint(x: x, y: y)
        node.xScale *= scale      // *=, so a mirrored toaster stays mirrored
        node.yScale *= scale
        // Freeze the flap at its base pose, so successive sheets are comparable.
        node.removeAllActions()
        node.enumerateChildNodes(withName: "//*") { child, _ in child.removeAllActions() }
        scene.addChild(node)
    }

    var designs = ToasterDesign.discoverAll()
    if let designFilter, !designFilter.isEmpty {
        let narrowed = designs.filter { $0.name.lowercased().contains(designFilter.lowercased()) }
        if !narrowed.isEmpty { designs = narrowed }
    }
    print("designs found: \(designs.map(\.name))")

    for (row, design) in designs.enumerated() {
        let y = 500 - CGFloat(row) * 250
        let steps = designs.count == 1 ? 8 : 6
        for step in 0..<steps {
            guard let t = Toaster(design: design, scaleFactor: 1, haze: 0, facing: 1) else { continue }
            t.poseForArtSheet(phase: Double(step) / Double(steps))
            place(t, 150 + CGFloat(step) * (1240 / CGFloat(steps)), y,
                  designs.count == 1 ? 0.9 : 1.05)
        }
        let label = SKLabelNode(text: design.name)
        label.fontName = "Menlo"
        label.fontSize = 15
        label.fontColor = .gray
        label.horizontalAlignmentMode = .left
        label.position = CGPoint(x: 30, y: y + 95)
        scene.addChild(label)
    }

    place(Toast(scaleFactor: 1, haze: 0), 1330, 120, 1.4)
    return scene
}

/// Render a scene to a PNG with no view and no window server.
///
/// `SKView.texture(from:)` — which every capture here used to go through — needs a live
/// rendering view. Without one it does not fail, it *hangs*: two of these were found still
/// running hours later, so `--artsheet` and `--snapshot` simply did not work. `SKRenderer`
/// is the supported headless path and draws into a Metal texture we can read back.
///
/// `seconds` is simulated rather than waited out, by stepping the renderer's clock. That
/// makes `--snapshot` deterministic as well as fast: the same delay renders the same frame
/// every time, which a wall-clock wait never did.
func renderOffscreen(scene: SKScene, size: CGSize, seconds: TimeInterval,
                     to path: String) -> Bool {
    guard let device = MTLCreateSystemDefaultDevice(),
          let queue = device.makeCommandQueue() else {
        FileHandle.standardError.write(Data("capture: no Metal device\n".utf8))
        return false
    }

    let width = Int(size.width), height = Int(size.height)

    // `.resizeFill` sizes the scene from its view, and there is no view here — the scene
    // collapses and renders nothing but its clear colour. This is the whole reason the
    // first offscreen attempts came back blank, and it is silent: the scene reports the
    // right size and the right children throughout.
    if scene.scaleMode == .resizeFill { scene.scaleMode = .fill }
    scene.size = size

    let renderer = SKRenderer(device: device)
    renderer.scene = scene
    (scene as? SkyToastScene)?.buildIfNeeded()

    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .shared
    guard let target = device.makeTexture(descriptor: descriptor) else { return false }

    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = target
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)

    // SpriteKit's clock is absolute, not relative: fed times starting at zero it treats
    // every frame as being in the distant past and renders nothing at all.
    let start = CACurrentMediaTime()
    let step = 1.0 / 60
    var clock = 0.0
    while clock < seconds {
        clock += step
        renderer.update(atTime: start + clock)
    }

    // Rendered twice. SpriteKit uploads textures lazily on the first pass through a new
    // renderer, and that pass comes back empty.
    for pass_ in 0..<2 {
        guard let buffer = queue.makeCommandBuffer() else { return false }
        if pass_ == 1 { renderer.update(atTime: start + clock + step) }
        renderer.render(withViewport: CGRect(origin: .zero, size: size),
                        commandBuffer: buffer, renderPassDescriptor: pass)
        buffer.commit()
        buffer.waitUntilCompleted()
    }

    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    pixels.withUnsafeMutableBytes { raw in
        target.getBytes(raw.baseAddress!, bytesPerRow: bytesPerRow,
                        from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    }

    // Metal hands back BGRA with the origin at the top left; Core Graphics is told so
    // rather than the rows being shuffled by hand.
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                            | CGBitmapInfo.byteOrder32Little.rawValue)
    guard let provider = CGDataProvider(data: Data(pixels) as CFData),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let image = CGImage(width: width, height: height, bitsPerComponent: 8,
                              bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: space,
                              bitmapInfo: info, provider: provider, decode: nil,
                              shouldInterpolate: false, intent: .defaultIntent),
          let data = NSBitmapImageRep(cgImage: image)
              .representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write(Data("capture: PNG encode failed\n".utf8))
        return false
    }
    do {
        try data.write(to: URL(fileURLWithPath: path))
        print("wrote \(path)")
        return true
    } catch {
        FileHandle.standardError.write(Data("capture: \(error)\n".utf8))
        return false
    }
}

final class PreviewDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var skView: SKView?
    private var scene: SKScene?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let size = posePath != nil ? CGSize(width: 1480, height: 700)
                 : wantsArtSheet ? CGSize(width: 1420, height: 700)
                                 : CGSize(width: 1280, height: 800)

        // Capture modes build no window at all. The scene renders through SKRenderer,
        // which needs neither a view nor a window server.
        if let path = snapshotPath ?? artSheetPath ?? posePath {
            let scene: SKScene = posePath != nil ? buildPoseSheet(size: size)
                : wantsArtSheet ? buildArtSheet(size: size)
                : SkyToastScene(size: size, maxToasters: 18, starCount: 200,
                                designFilter: designFilter)
            let seconds = snapshotPath != nil ? snapshotDelay : 0.2
            exit(renderOffscreen(scene: scene, size: size, seconds: seconds, to: path) ? 0 : 1)
        }

        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: 80, y: 80), size: size),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "SkyToast preview"

        let skView = SKView(frame: NSRect(origin: .zero, size: size))
        skView.autoresizingMask = [.width, .height]
        skView.ignoresSiblingOrder = true
        skView.showsFPS = snapshotPath == nil && !wantsArtSheet
        skView.showsNodeCount = skView.showsFPS
        window.contentView = skView

        let scene: SKScene = posePath != nil ? buildPoseSheet(size: size)
            : wantsArtSheet ? buildArtSheet(size: size)
            : SkyToastScene(size: size, maxToasters: 18, starCount: 200,
                            designFilter: designFilter)
        skView.presentScene(scene)

        window.makeKeyAndOrderFront(nil)
        self.window = window
        self.skView = skView
        self.scene = scene

    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = PreviewDelegate()
app.delegate = delegate
app.setActivationPolicy(snapshotPath == nil && artSheetPath == nil && posePath == nil ? .regular : .accessory)
app.run()
