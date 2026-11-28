import AppKit

// Rasterises a wing SVG to a transparent PNG, dropping the authoring marks.
//
// The pack's own PNG renders are unusable: they came out fully opaque on a white
// background, with a gold pivot dot and a drop shadow baked in. The SVGs are clean
// vector sources with no background, so re-rendering from those gives real alpha, any
// resolution we like, and a chance to strip the marks first:
//
//   - the shadow  <ellipse ... filter="url(#softShadow)"/>   nothing to cast onto in space
//   - the pivot   <ellipse ... fill="url(#hinge)"/> and the small dark <circle/>
//     that sits on it — an authoring marker, not part of the wing
//
// Stripping is done on the markup rather than the pixels, so it removes the elements
// outright instead of trying to paint them out afterwards.
//
// Wireframe pose sets need one more thing: their strokes are authored black, which
// is invisible against this sky, so `--stroke <hex>` recolours them on the way through.
//
//   swiftc -O -o rendersvg Tools/rendersvg.swift
//   ./rendersvg in.svg out.png [scale] [--stroke '#e6e6f2']

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    FileHandle.standardError.write(Data("usage: rendersvg <in.svg> <out.png> [scale]\n".utf8))
    exit(2)
}
let scale = CGFloat(Double(arguments.count > 3 ? arguments[3] : "4") ?? 4)
let strokeColour: String? = {
    guard let i = arguments.firstIndex(of: "--stroke"), i + 1 < arguments.count else { return nil }
    return arguments[i + 1]
}()
/// Multiplies every stroke-width. Line-art wing sets are drawn at weights that vanish
/// once the sprite is scaled down to a toaster's wing: a width of 2 in a 220-unit
/// viewBox lands near one point on screen, which reads as a filament, not a feather.
let strokeScale: Double? = {
    guard let i = arguments.firstIndex(of: "--stroke-scale"), i + 1 < arguments.count else { return nil }
    return Double(arguments[i + 1])
}()
/// Widens the viewBox by this much on every side. Pose sets bake their rotation into
/// the artwork, and a wing swung to the end of its stroke reaches outside the viewBox
/// it was authored in — the render then cuts it off along a hard straight edge.
let pad: Double = {
    guard let i = arguments.firstIndex(of: "--pad"), i + 1 < arguments.count else { return 0 }
    return Double(arguments[i + 1]) ?? 0
}()
/// Removes a whole group by id, children and all. Needed for pivot guides: they are
/// marked display="none", which this SVG renderer does not honour.
let stripGroups: [String] = {
    var found: [String] = []
    for (i, a) in arguments.enumerated() where a == "--strip-group" && i + 1 < arguments.count {
        found.append(arguments[i + 1])
    }
    return found
}()

guard var markup = try? String(contentsOfFile: arguments[1], encoding: .utf8) else {
    FileHandle.standardError.write(Data("cannot read \(arguments[1])\n".utf8))
    exit(1)
}

/// Removes whole elements whose text contains `needle`, by widening out to the
/// enclosing `<` and `>`.
///
/// Never removes a `<g>`. One pack hangs its drop-shadow filter on the wing group
/// itself rather than on a separate ground ellipse, and stripping by marker alone
/// would delete the entire wing — an empty PNG, and not obviously so at a glance.
func dropElements(containing needle: String, from text: inout String) -> Int {
    var removed = 0
    var searchFrom = text.startIndex
    while let hit = text.range(of: needle, range: searchFrom..<text.endIndex) {
        guard let open = text.range(of: "<", options: .backwards, range: text.startIndex..<hit.lowerBound),
              let close = text.range(of: ">", range: hit.upperBound..<text.endIndex) else { break }
        let tag = text[text.index(after: open.lowerBound)...].prefix { !" >/".contains($0) }
        if tag == "g" || tag == "svg" {
            FileHandle.standardError.write(Data(
                "  keeping <\(tag)> that carries \(needle) — removing it would take its children too\n".utf8))
            searchFrom = hit.upperBound
            continue
        }
        text.removeSubrange(open.lowerBound..<close.upperBound)
        searchFrom = open.lowerBound
        removed += 1
    }
    return removed
}

var stripped = 0
for id in stripGroups {
    guard let open = markup.range(of: "<g id=\"\(id)\"") else { continue }
    // Walk to the matching close, so nesting inside the group cannot end it early.
    var depth = 0
    var cursor = open.lowerBound
    var closeEnd: String.Index?
    while cursor < markup.endIndex {
        guard let nextOpen = markup.range(of: "<g", range: cursor..<markup.endIndex) else { break }
        let nextClose = markup.range(of: "</g>", range: cursor..<markup.endIndex)
        if let nextClose, nextClose.lowerBound < nextOpen.lowerBound {
            depth -= 1
            cursor = nextClose.upperBound
            if depth == 0 { closeEnd = nextClose.upperBound; break }
        } else {
            depth += 1
            cursor = nextOpen.upperBound
        }
    }
    if closeEnd == nil, let onlyClose = markup.range(of: "</g>", range: open.upperBound..<markup.endIndex) {
        closeEnd = onlyClose.upperBound
    }
    if let closeEnd {
        markup.removeSubrange(open.lowerBound..<closeEnd)
        stripped += 1
    }
}

// Authoring marks: soft shadow, the gold hinge blob and its pin, and the red pivot
// dot used by the wireframe sets.
for marker in ["url(#softShadow)", "url(#hinge)", "fill=\"#7d5a12\"", "fill=\"red\"", "fill=\"#ff0000\""] {
    stripped += dropElements(containing: marker, from: &markup)
}

if let strokeScale {
    var scaled = ""
    var rest = Substring(markup)
    while let hit = rest.range(of: "stroke-width=\"") {
        scaled += rest[rest.startIndex..<hit.upperBound]
        rest = rest[hit.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { break }
        let value = Double(rest[rest.startIndex..<end]) ?? 1
        scaled += String(format: "%.2f", value * strokeScale)
        rest = rest[end...]
    }
    markup = scaled + rest
}

if let strokeColour {
    markup = markup.replacingOccurrences(of: "stroke=\"black\"", with: "stroke=\"\(strokeColour)\"")
    markup = markup.replacingOccurrences(of: "stroke=\"#000\"", with: "stroke=\"\(strokeColour)\"")
    markup = markup.replacingOccurrences(of: "stroke=\"#000000\"", with: "stroke=\"\(strokeColour)\"")
}

if pad > 0, let box = markup.range(of: "viewBox=\"") {
    let rest = markup[box.upperBound...]
    if let end = rest.firstIndex(of: "\"") {
        let numbers = rest[rest.startIndex..<end].split(separator: " ").compactMap { Double($0) }
        if numbers.count == 4 {
            let widened = "\(numbers[0] - pad) \(numbers[1] - pad) " +
                          "\(numbers[2] + pad * 2) \(numbers[3] + pad * 2)"
            markup.replaceSubrange(rest.startIndex..<end, with: widened)
            // width/height attributes, if present, must grow to match or the extra
            // area is simply squeezed back out again.
            for (name, value) in [("width", numbers[2] + pad * 2), ("height", numbers[3] + pad * 2)] {
                guard let attr = markup.range(of: " \(name)=\"") else { continue }
                let tail = markup[attr.upperBound...]
                guard let stop = tail.firstIndex(of: "\"") else { continue }
                markup.replaceSubrange(tail.startIndex..<stop, with: String(Int(value)))
            }
        }
    }
}

// Round-trip through a temp file: NSImage's SVG rep loads from a URL.
let temp = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("skytoast-\(UUID().uuidString).svg")
try markup.write(to: temp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: temp) }

guard let image = NSImage(contentsOf: temp), image.size.width > 0 else {
    FileHandle.standardError.write(Data("could not rasterise \(arguments[1]) — no SVG support?\n".utf8))
    exit(1)
}

let width = Int((image.size.width * scale).rounded())
let height = Int((image.size.height * scale).rounded())
guard let ctx = CGContext(data: nil, width: width, height: height,
                          bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
ctx.interpolationQuality = .high
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
image.draw(in: NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)),
           from: .zero, operation: .sourceOver, fraction: 1)
NSGraphicsContext.restoreGraphicsState()

guard let out = ctx.makeImage(),
      let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: arguments[2]))
print(String(format: "%@ -> %@   %dx%d, stripped %d authoring element(s)",
             (arguments[1] as NSString).lastPathComponent,
             (arguments[2] as NSString).lastPathComponent, width, height, stripped))
