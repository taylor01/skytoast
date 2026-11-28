import AppKit

// Closes transparent holes punched *inside* delivered artwork.
//
// The body cutout arrived with its near-black details keyed out along with the
// background: the lever knob, the lever groove and the interiors of the toast slots
// were all fully transparent, so stars and the far wing showed straight through the
// toaster in flight.
//
// A hole is any transparent pixel that cannot be reached from the image border, so
// the background around the artwork is never touched. Holes are then inpainted by
// growing inward from their edges, taking the colour of neighbouring solid pixels —
// which recovers the lever's grey and the slots' black rather than flooding
// everything with one flat colour.
//
//   swiftc -O -o fillholes Tools/fillholes.swift
//   ./fillholes in.png out.png

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    FileHandle.standardError.write(Data("usage: fillholes <in.png> <out.png>\n".utf8))
    exit(2)
}

guard let source = NSImage(contentsOfFile: arguments[1])?
        .cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    FileHandle.standardError.write(Data("cannot read \(arguments[1])\n".utf8))
    exit(1)
}

let width = source.width, height = source.height
var pixels = [UInt8](repeating: 0, count: width * height * 4)
guard let ctx = CGContext(data: &pixels, width: width, height: height,
                          bitsPerComponent: 8, bytesPerRow: width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
ctx.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))

@inline(__always) func isClear(_ p: Int) -> Bool { pixels[p * 4 + 3] < 40 }

// Everything transparent that the border can reach is background, not a hole.
var outside = [Bool](repeating: false, count: width * height)
var stack: [Int] = []
for x in 0..<width { stack.append(x); stack.append((height - 1) * width + x) }
for y in 0..<height { stack.append(y * width); stack.append(y * width + width - 1) }
while let p = stack.popLast() {
    if outside[p] || !isClear(p) { continue }
    outside[p] = true
    let x = p % width, y = p / width
    if x > 0 { stack.append(p - 1) }
    if x < width - 1 { stack.append(p + 1) }
    if y > 0 { stack.append(p - width) }
    if y < height - 1 { stack.append(p + width) }
}

var hole = [Bool](repeating: false, count: width * height)
var holeCount = 0
for p in 0..<(width * height) where isClear(p) && !outside[p] {
    hole[p] = true
    holeCount += 1
}

// Grow the solid artwork inward one ring at a time until the holes are gone.
var remaining = holeCount
var pass = 0
while remaining > 0 && pass < 64 {
    pass += 1
    var filledThisPass: [(Int, Int, Int, Int)] = []
    for y in 0..<height { for x in 0..<width {
        let p = y * width + x
        guard hole[p] else { continue }
        var r = 0, g = 0, b = 0, n = 0
        for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
            let nx = x + dx, ny = y + dy
            guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
            let q = (ny * width + nx)
            guard !hole[q], !outside[q], pixels[q * 4 + 3] > 200 else { continue }
            r += Int(pixels[q * 4]); g += Int(pixels[q * 4 + 1]); b += Int(pixels[q * 4 + 2]); n += 1
        }}
        if n > 0 { filledThisPass.append((p, r / n, g / n, b / n)) }
    }}
    if filledThisPass.isEmpty { break }
    for (p, r, g, b) in filledThisPass {
        pixels[p * 4] = UInt8(r); pixels[p * 4 + 1] = UInt8(g)
        pixels[p * 4 + 2] = UInt8(b); pixels[p * 4 + 3] = 255
        hole[p] = false
        remaining -= 1
    }
}

guard let out = CGContext(data: &pixels, width: width, height: height,
                          bitsPerComponent: 8, bytesPerRow: width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let image = out.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
    exit(1)
}
try png.write(to: URL(fileURLWithPath: arguments[2]))
print(String(format: "%@ -> %@   filled %d interior px in %d passes%@",
             (arguments[1] as NSString).lastPathComponent,
             (arguments[2] as NSString).lastPathComponent,
             holeCount - remaining, pass,
             remaining > 0 ? "  (\(remaining) unreachable, left clear)" : ""))
