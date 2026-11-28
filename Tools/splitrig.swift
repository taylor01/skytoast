import AppKit

// Splits a rigged wing SVG into one PNG per animated group.
//
// The handoff asks for the wing's groups — wing-root, primary-feathers,
// secondary-feathers, coverts — to be transformed continuously every frame, and
// explicitly rules out both swapping discrete poses and reparsing SVG per frame.
// SpriteKit cannot transform groups inside a rasterised SVG, but it does not need to:
// rasterise each group once, then move the resulting sprites. Same transform algebra,
// no per-frame rasterising.
//
// Every layer is rendered on one shared, padded canvas so they all sit in the same
// coordinate frame. That is what lets the runtime place each layer's own pivot without
// any per-layer offset bookkeeping, and it is why the layers cannot be cropped
// individually — different crops would shift their pivots apart and the wing would
// come apart at the root.
//
//   swiftc -O -o splitrig Tools/splitrig.swift
//   ./splitrig wing.svg out/prefix <scale> <pad> group1 group2 ...

let arguments = CommandLine.arguments
guard arguments.count >= 6,
      let scale = Double(arguments[3]),
      let pad = Double(arguments[4]) else {
    FileHandle.standardError.write(Data(
        "usage: splitrig <in.svg> <outPrefix> <scale> <pad> <group>...\n".utf8))
    exit(2)
}
let inputPath = arguments[1], outputPrefix = arguments[2]
/// Renders onto an explicit frame in source-viewBox units instead of deriving one
/// from padding, so layers can be produced on a canvas an art spec dictates.
let explicitFrame: [Double]? = {
    guard let i = arguments.firstIndex(of: "--frame"), i + 1 < arguments.count else { return nil }
    let parts = arguments[i + 1].split(separator: " ").compactMap { Double($0) }
    return parts.count == 4 ? parts : nil
}()
/// Positional group names, skipping any flag and the value that follows it.
let groupIDs: [String] = {
    var names: [String] = []
    var index = 5
    while index < arguments.count {
        let argument = arguments[index]
        if argument.hasPrefix("--") { index += 2; continue }
        names.append(argument)
        index += 1
    }
    return names
}()

guard let source = try? String(contentsOfFile: inputPath, encoding: .utf8) else {
    FileHandle.standardError.write(Data("cannot read \(inputPath)\n".utf8)); exit(1)
}

/// The span of `<g id="X"> ... </g>`, counting nesting so an inner group cannot end it.
func groupRange(_ id: String, in text: String) -> Range<String.Index>? {
    guard let open = text.range(of: "<g id=\"\(id)\"") else { return nil }
    var depth = 0
    var cursor = open.lowerBound
    while cursor < text.endIndex {
        let nextOpen = text.range(of: "<g", range: cursor..<text.endIndex)
        let nextClose = text.range(of: "</g>", range: cursor..<text.endIndex)
        guard let nextClose else { return nil }
        if let nextOpen, nextOpen.lowerBound < nextClose.lowerBound {
            depth += 1
            cursor = nextOpen.upperBound
        } else {
            depth -= 1
            cursor = nextClose.upperBound
            if depth == 0 { return open.lowerBound..<nextClose.upperBound }
        }
    }
    return nil
}

guard let viewBoxAttr = source.range(of: "viewBox=\""),
      let viewBoxEnd = source[viewBoxAttr.upperBound...].firstIndex(of: "\"") else {
    FileHandle.standardError.write(Data("no viewBox\n".utf8)); exit(1)
}
let viewBox = source[viewBoxAttr.upperBound..<viewBoxEnd].split(separator: " ").compactMap { Double($0) }
guard viewBox.count == 4 else { FileHandle.standardError.write(Data("bad viewBox\n".utf8)); exit(1) }

let defs: String = {
    guard let open = source.range(of: "<defs"), let close = source.range(of: "</defs>") else { return "" }
    return String(source[open.lowerBound..<close.upperBound])
}()

// The frame every layer shares.
let originX = explicitFrame?[0] ?? (viewBox[0] - pad)
let originY = explicitFrame?[1] ?? (viewBox[1] - pad)
let frameW = explicitFrame?[2] ?? (viewBox[2] + pad * 2)
let frameH = explicitFrame?[3] ?? (viewBox[3] + pad * 2)
let pixelW = Int((frameW * scale).rounded()), pixelH = Int((frameH * scale).rounded())

func rasterise(_ body: String, to path: String) -> Bool {
    let markup = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="\(originX) \(originY) \(frameW) \(frameH)" \
    width="\(Int(frameW))" height="\(Int(frameH))">\(defs)\(body)</svg>
    """
    let temp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("skytoast-layer-\(UUID().uuidString).svg")
    guard (try? markup.write(to: temp, atomically: true, encoding: .utf8)) != nil,
          let image = NSImage(contentsOf: temp), image.size.width > 0,
          let ctx = CGContext(data: nil, width: pixelW, height: pixelH, bitsPerComponent: 8,
                              bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
    defer { try? FileManager.default.removeItem(at: temp) }
    ctx.interpolationQuality = .high
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    image.draw(in: NSRect(x: 0, y: 0, width: pixelW, height: pixelH),
               from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    guard let out = ctx.makeImage(),
          let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: URL(fileURLWithPath: path))) != nil
}

// Each named group on its own.
for id in groupIDs {
    guard let range = groupRange(id, in: source) else {
        FileHandle.standardError.write(Data("group '\(id)' not found\n".utf8)); exit(1)
    }
    let path = "\(outputPrefix)-\(id).png"
    guard rasterise(String(source[range]), to: path) else {
        FileHandle.standardError.write(Data("failed rendering \(id)\n".utf8)); exit(1)
    }
    print("  \(id) -> \((path as NSString).lastPathComponent)")
}

// Whatever remains of the wing once the named groups are taken out — the shoulder and
// arm shapes that are direct children of wing-root, and which no group id can select.
if let rootRange = groupRange("wing-root", in: source) {
    var remainder = String(source[rootRange])
    for id in groupIDs where id != "wing-root" {
        if let inner = groupRange(id, in: remainder) { remainder.removeSubrange(inner) }
    }
    let path = "\(outputPrefix)-base.png"
    if rasterise(remainder, to: path) {
        print("  base (wing-root remainder) -> \((path as NSString).lastPathComponent)")
    }
}

print(String(format: "  shared frame: viewBox %.0f %.0f %.0f %.0f at %.0fx -> %dx%d px",
             originX, originY, frameW, frameH, scale, pixelW, pixelH))
