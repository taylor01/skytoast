import AppKit

// Crops a set of pose images to their shared content box.
//
// Pose sets must be rendered with the viewBox widened, or the extreme poses get
// clipped where the wing swings outside the box it was authored in. That padding is
// mostly empty, and paying for it in every texture is wasteful — 18 poses at full
// padded size is tens of megabytes of mostly nothing.
//
// So: measure the union of every pose's content, crop them all to that one box, and
// report where the pivot ended up. Cropping to a *shared* box matters — cropping each
// pose to its own bounds would shift the hinge from frame to frame and the wing would
// jump around its own root.
//
//   swiftc -O -o packposes Tools/packposes.swift
//   ./packposes <pivotX> <pivotY> <margin> <a.png> <b.png> ...

let arguments = CommandLine.arguments
guard arguments.count >= 5,
      let pivotX = Double(arguments[1]),
      let pivotY = Double(arguments[2]),
      let margin = Int(arguments[3]) else {
    FileHandle.standardError.write(Data(
        "usage: packposes <pivotX> <pivotY> <margin> <png>...\n".utf8))
    exit(2)
}
let paths = Array(arguments.dropFirst(4))

func load(_ path: String) -> (CGImage, [UInt8], Int, Int)? {
    guard let image = NSImage(contentsOfFile: path)?
            .cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let w = image.width, h = image.height
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (image, pixels, w, h)
}

var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
var size: (Int, Int)?

for path in paths {
    guard let (_, pixels, w, h) = load(path) else {
        FileHandle.standardError.write(Data("cannot read \(path)\n".utf8)); exit(1)
    }
    if let size, size != (w, h) {
        FileHandle.standardError.write(Data("pose sizes differ; they must share a canvas\n".utf8))
        exit(1)
    }
    size = (w, h)
    for y in 0..<h { for x in 0..<w where pixels[(y * w + x) * 4 + 3] > 6 {
        minX = min(minX, x); maxX = max(maxX, x)
        minY = min(minY, y); maxY = max(maxY, y)
    }}
}

guard let (width, height) = size, maxX >= minX else {
    FileHandle.standardError.write(Data("no content found\n".utf8)); exit(1)
}

let cropX = max(0, minX - margin), cropY = max(0, minY - margin)
let cropW = min(width - cropX, maxX - minX + 1 + margin * 2)
let cropH = min(height - cropY, maxY - minY + 1 + margin * 2)

for path in paths {
    guard let (image, _, _, _) = load(path),
          let cropped = image.cropping(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)),
          let png = NSBitmapImageRep(cgImage: cropped).representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write(Data("crop failed for \(path)\n".utf8)); exit(1)
    }
    try png.write(to: URL(fileURLWithPath: path))
}

// CGImage crops from the top-left, which is also how manifest pivots are expressed.
print(String(format: "%d poses  %dx%d -> %dx%d   pivot %.0f,%.0f -> %.0f,%.0f",
             paths.count, width, height, cropW, cropH,
             pivotX, pivotY, pivotX - Double(cropX), pivotY - Double(cropY)))
