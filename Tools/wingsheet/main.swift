import AppKit
import simd

// The wing artwork, rendered straight to a PNG with Core Graphics.
//
//   ./wingsheet.sh out.png [--design rigged]
//
// This is the loop for iterating on `Sources/WingSkin.swift`. It is deliberately not
// SpriteKit: `./preview.sh --artsheet` captures through `SKView.texture(from:)`, which
// needs a live rendering view and hangs outright without one, so the artwork could not be
// looked at at all. Nothing here builds a view, a scene or a node.
//
// The eight poses are the ones on the design sheet, at the same cycle fractions, so a
// render can be laid beside it and compared pose for pose.

private func stringArgument(_ flag: String) -> String? {
    guard let i = CommandLine.arguments.firstIndex(of: flag),
          i + 1 < CommandLine.arguments.count else { return nil }
    return CommandLine.arguments[i + 1]
}

let outputPath = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("--") }
    ?? "build/wingsheet.png"
let designFilter = stringArgument("--design")

/// The design sheet's own labels and cycle fractions.
let sheetPoses: [(String, CGFloat)] = [
    ("FULL DOWN", 0.00), ("DOWNSTROKE", 0.12), ("MID DOWN", 0.25), ("BOTTOM", 0.38),
    ("UPSTROKE START", 0.50), ("MID UPSTROKE", 0.62), ("HIGH UPSTROKE", 0.75),
    ("FULL UP", 0.88),
]

var designs = ToasterDesign.discoverAll().filter { $0.wings.near.procedural != nil }
if let designFilter, !designFilter.isEmpty {
    let narrowed = designs.filter { $0.name.lowercased().contains(designFilter.lowercased()) }
    if !narrowed.isEmpty { designs = narrowed }
}
guard let design = designs.first,
      let nearSpec = design.wings.near.procedural,
      let farSpec = design.wings.far.procedural else {
    FileHandle.standardError.write(Data("wingsheet: no design with procedural wings\n".utf8))
    exit(1)
}
print("design: \(design.name)")

/// Viewing-angle overrides, so a candidate mount can be rendered against the manifest's
/// without editing the manifest. The two numbers are coupled — `dihedralBias` was pushed
/// as far as it is only to keep the far wing from going edge-on at the manifest's `yaw` —
/// so trying one without the other says very little.
let yawOverride = Double(stringArgument("--yaw") ?? "")
let dihedralOverride = Double(stringArgument("--dihedral") ?? "")

func resolve(_ spec: ToasterDesign.Procedural, far: Bool) -> ResolvedWing {
    let base = design.resolveWing(spec, far: far)
    guard yawOverride != nil || dihedralOverride != nil else { return base }
    let yaw = yawOverride ?? (spec.yaw ?? 0.42)
    let view = WingView(yaw: yaw, pitch: spec.pitch ?? 0.52)
    let frontIsMirrored = sin(yaw) > 0
    let skin = WingSkin(chain: base.chain, view: view,
                        mirrored: far ? !frontIsMirrored : frontIsMirrored,
                        shoulderOffset: spec.bodyHalfWidth ?? 0,
                        dihedralBias: dihedralOverride ?? (spec.dihedralBias ?? 0),
                        far: far)
    return ResolvedWing(beat: base.beat, chain: base.chain, view: view, skin: skin,
                        scale: base.scale, phaseOffset: base.phaseOffset,
                        mountRotation: base.mountRotation)
}

let near = resolve(nearSpec, far: false)
let far = resolve(farSpec, far: true)

/// The body PNG, so a pose can be judged where it actually sits rather than in isolation.
let bodyImage: CGImage? = {
    let url = design.directory.appendingPathComponent(design.body.src)
    guard let data = NSImage(contentsOf: url) else { return nil }
    var rect = CGRect(origin: .zero, size: data.size)
    return data.cgImage(forProposedRect: &rect, context: nil, hints: nil)
}()

let canvasHeight = design.canvas.height
func fromCanvas(_ p: [CGFloat]) -> CGPoint { CGPoint(x: p[0], y: canvasHeight - p[1]) }
let bodyHome = fromCanvas(design.body.position)

/// One toaster, drawn in canvas units with the body pivot at the context's origin.
///
/// Mirrors `Toaster.init`'s node stack rather than approximating it: far wing, body, near
/// wing, each wing translated to its attach point, turned by its mount rotation and
/// scaled by the manifest's wing scale. If this drifts from the runtime the sheet stops
/// being evidence.
func drawToaster(cycleFraction f: CGFloat, into ctx: CGContext, wingsOnly: Bool = false) {
    func drawWing(_ resolved: ResolvedWing, _ spec: ToasterDesign.Procedural) {
        let shifted = CGFloat(Double(f) + resolved.phaseOffset)
        let pose = resolved.beat.pose(atPhase: resolved.beat.phase(atCycleFraction: shifted))
        ctx.saveGState()
        let attach = fromCanvas(spec.attachToBody)
        ctx.translateBy(x: attach.x - bodyHome.x, y: attach.y - bodyHome.y)
        ctx.rotate(by: resolved.mountRotation)
        ctx.scaleBy(x: resolved.scale, y: resolved.scale)
        resolved.skin.draw(pose, into: ctx)
        ctx.restoreGState()
    }

    drawWing(far, farSpec)
    if !wingsOnly, let bodyImage {
        let w = CGFloat(bodyImage.width), h = CGFloat(bodyImage.height)
        // The manifest's pivot is top-left origin, so its y measures down from the top of
        // the image while the context measures up from the bottom.
        ctx.draw(bodyImage, in: CGRect(x: -design.body.pivot[0],
                                       y: -(h - design.body.pivot[1]),
                                       width: w, height: h))
    }
    drawWing(near, nearSpec)
}

// MARK: - Strip

/// `--strip N` replaces the sheet with N evenly spaced frames of the whole toaster, in
/// reading order. The eight sheet poses are for judging artwork; this is for judging
/// *motion* — consecutive frames sit side by side, so a pose that jumps, or a stretch
/// where nothing moves, is visible as a break in the row.
if let count = Int(stringArgument("--strip") ?? ""), count > 0 {
    let perRow = 8
    let rows = (count + perRow - 1) / perRow
    let tile = CGSize(width: 250, height: 230)
    let size = CGSize(width: tile.width * CGFloat(perRow), height: tile.height * CGFloat(rows))
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                              bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        exit(1)
    }
    ctx.setFillColor(CGColor(srgbRed: 0.04, green: 0.05, blue: 0.07, alpha: 1))
    ctx.fill(CGRect(origin: .zero, size: size))
    let wingsOnly = CommandLine.arguments.contains("--wings-only")
    for i in 0..<count {
        let column = i % perRow, row = i / perRow
        ctx.saveGState()
        ctx.translateBy(x: tile.width * (CGFloat(column) + 0.45),
                        y: size.height - tile.height * (CGFloat(row) + 0.55))
        ctx.scaleBy(x: Toaster.canvasToPoints * 1.5, y: Toaster.canvasToPoints * 1.5)
        drawToaster(cycleFraction: CGFloat(i) / CGFloat(count), into: ctx, wingsOnly: wingsOnly)
        ctx.restoreGState()
    }
    guard let image = ctx.makeImage(),
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { exit(1) }
    try! data.write(to: URL(fileURLWithPath: outputPath))
    print("wrote \(outputPath)")
    exit(0)
}

// MARK: - Sheet

let columns = sheetPoses.count
let cell = CGSize(width: 300, height: 300)
let sheet = CGSize(width: cell.width * CGFloat(columns), height: 1000)

guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(data: nil, width: Int(sheet.width), height: Int(sheet.height),
                          bitsPerComponent: 8, bytesPerRow: 0, space: space,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    FileHandle.standardError.write(Data("wingsheet: no context\n".utf8))
    exit(1)
}
ctx.setShouldAntialias(true)
ctx.setAllowsAntialiasing(true)
ctx.interpolationQuality = .high
ctx.setFillColor(CGColor(srgbRed: 0.04, green: 0.05, blue: 0.07, alpha: 1))
ctx.fill(CGRect(origin: .zero, size: sheet))

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

func label(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 13,
           _ colour: NSColor = .gray) {
    NSAttributedString(string: s, attributes: [.foregroundColor: colour,
        .font: NSFont(name: "Menlo", size: size)!]).draw(at: NSPoint(x: x, y: y))
}

let mount = String(format: "yaw %.3f   dihedralBias %.2f",
                   yawOverride ?? (nearSpec.yaw ?? 0.42),
                   dihedralOverride ?? (nearSpec.dihedralBias ?? 0))
let overridden = yawOverride != nil || dihedralOverride != nil
label("WING SKIN — \(design.name)", 24, sheet.height - 40, 20, .white)
label("\(mount)\(overridden ? "   [override]" : "   [manifest]")",
      24, sheet.height - 64, 13,
      overridden ? NSColor(srgbRed: 1, green: 0.76, blue: 0.30, alpha: 1)
                 : NSColor(white: 0.55, alpha: 1))

// Row 1: the whole toaster, at roughly the size the scene draws it.
let rowOneY = sheet.height - 260
label("in place — canvasToPoints x 1.0", 24, rowOneY + 118, 12,
      NSColor(white: 0.5, alpha: 1))
for (i, entry) in sheetPoses.enumerated() {
    let origin = CGPoint(x: cell.width * CGFloat(i) + cell.width / 2, y: rowOneY)
    ctx.saveGState()
    ctx.translateBy(x: origin.x, y: origin.y)
    ctx.scaleBy(x: Toaster.canvasToPoints, y: Toaster.canvasToPoints)
    drawToaster(cycleFraction: entry.1, into: ctx)
    ctx.restoreGState()
    label(entry.0, cell.width * CGFloat(i) + 14, rowOneY - 112, 11,
          entry.1 < 0.5 ? NSColor(srgbRed: 0.36, green: 0.85, blue: 0.44, alpha: 1)
                        : NSColor(srgbRed: 0.30, green: 0.74, blue: 0.90, alpha: 1))
    label(String(format: "t = %.2f", entry.1), cell.width * CGFloat(i) + 14,
          rowOneY - 128, 11, NSColor(white: 0.45, alpha: 1))
}

// Row 2: the near wing alone and much larger, which is where the artwork is judged.
//
// `--zoom a,b,c,d` replaces the eight sheet poses with four arbitrary cycle fractions
// spread across the same width, for looking closely at whichever quarter of the stroke is
// misbehaving. The fold at the top of the upstroke is the usual culprit and the sheet's
// own spacing puts only two frames in it.
let zoomed: [(String, CGFloat)]? = stringArgument("--zoom").map { spec in
    spec.split(separator: ",").compactMap(Double.init)
        .map { (String(format: "t = %.2f", $0), CGFloat($0)) }
}
let rowTwoPoses = zoomed ?? sheetPoses
let rowTwoScale: CGFloat = zoomed == nil ? 0.62 : 1.15
let rowTwoY: CGFloat = 300
label("near wing alone — x \(String(format: "%.2f", rowTwoScale))",
      24, rowTwoY + 250, 12, NSColor(white: 0.5, alpha: 1))
let rowTwoStep = sheet.width / CGFloat(max(1, rowTwoPoses.count))
for (i, entry) in rowTwoPoses.enumerated() {
    ctx.saveGState()
    ctx.translateBy(x: rowTwoStep * CGFloat(i) + rowTwoStep / 2, y: rowTwoY)
    ctx.scaleBy(x: rowTwoScale, y: rowTwoScale)
    let shifted = CGFloat(Double(entry.1) + near.phaseOffset)
    let pose = near.beat.pose(atPhase: near.beat.phase(atCycleFraction: shifted))
    near.skin.draw(pose, into: ctx)
    ctx.restoreGState()
    if zoomed != nil {
        label(entry.0, rowTwoStep * CGFloat(i) + 20, rowTwoY - 240, 12,
              NSColor(white: 0.6, alpha: 1))
    }
}

// Row 3: the pair with no body, so the far wing can be seen at all.
let rowThreeY: CGFloat = 90
label("both wings, no body — canvasToPoints x 1.6", 24, rowThreeY + 120, 12,
      NSColor(white: 0.5, alpha: 1))
for (i, entry) in sheetPoses.enumerated() {
    ctx.saveGState()
    ctx.translateBy(x: cell.width * CGFloat(i) + cell.width / 2, y: rowThreeY)
    ctx.scaleBy(x: Toaster.canvasToPoints * 1.6, y: Toaster.canvasToPoints * 1.6)
    drawToaster(cycleFraction: entry.1, into: ctx, wingsOnly: true)
    ctx.restoreGState()
}

NSGraphicsContext.restoreGraphicsState()

guard let image = ctx.makeImage(),
      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
else {
    FileHandle.standardError.write(Data("wingsheet: PNG encode failed\n".utf8))
    exit(1)
}
try! data.write(to: URL(fileURLWithPath: outputPath))
print("wrote \(outputPath)")
