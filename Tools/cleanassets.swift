import AppKit

// Strips the opaque backing rectangle out of the delivered artwork cutouts.
//
// The wing PNGs arrive with roughly half their area filled by a flat grey block:
// the alpha was cut as a rectangle rather than around the wing, so on a black sky
// they would render as grey boxes. A colour key is no use — the wing is white and
// the block is grey, but the wing's own shading runs through the same greys.
//
// Instead this floods inward from the borders and stops at the wing's dark outline,
// so only background actually connected to the edge is removed. Interior shading is
// untouched because the outline encloses it.
//
//   swiftc -O -o cleanassets Tools/cleanassets.swift
//   ./cleanassets in.png out.png

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    FileHandle.standardError.write(Data("usage: cleanassets <in.png> <out.png>\n".utf8))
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

/// Background is anything mid-toned and near-neutral: above the wing's ink outline,
/// below its white. The lower bound must stay well clear of the wing's own grey
/// shading — drop it too far and the fill slips through a gap in the outline and
/// hollows the wing out from the inside.
@inline(__always) func isBacking(_ p: Int) -> Bool {
    let i = p * 4
    if pixels[i + 3] < 8 { return true }              // already transparent
    let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
    let brightest = max(r, max(g, b)), darkest = min(r, min(g, b))
    return brightest - darkest < 34 && darkest > 95 && brightest < 232
}

@inline(__always) func brightest(_ p: Int) -> Int {
    let i = p * 4
    return max(Int(pixels[i]), max(Int(pixels[i + 1]), Int(pixels[i + 2])))
}

var background = [Bool](repeating: false, count: width * height)
var stack: [Int] = []
for x in 0..<width { stack.append(x); stack.append((height - 1) * width + x) }
for y in 0..<height { stack.append(y * width); stack.append(y * width + width - 1) }

while let p = stack.popLast() {
    if background[p] || !isBacking(p) { continue }
    background[p] = true
    let x = p % width, y = p / width
    if x > 0 { stack.append(p - 1) }
    if x < width - 1 { stack.append(p + 1) }
    if y > 0 { stack.append(p - width) }
    if y < height - 1 { stack.append(p + width) }
}

// The block's own anti-aliased border is darker than the fill will eat, and survives
// as a faint rectangle. Nibble it away: a stray border pixel touches cleared space
// and other dark pixels, whereas the wing's outline always backs onto its white
// interior, so requiring "no bright neighbour" spares the wing.
for _ in 0..<4 {
    var doomed: [Int] = []
    for y in 1..<(height - 1) { for x in 1..<(width - 1) {
        let p = y * width + x
        if background[p] || brightest(p) > 150 { continue }
        var touchesCleared = false, touchesBright = false
        for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
            let q = (y + dy) * width + x + dx
            if background[q] { touchesCleared = true } else if brightest(q) > 205 { touchesBright = true }
        }}
        if touchesCleared && !touchesBright { doomed.append(p) }
    }}
    if doomed.isEmpty { break }
    for p in doomed { background[p] = true }
}

// Measure how much solid artwork this removes, *before* clearing it — afterwards
// every cleared pixel reads as transparent and the number is always zero.
//
// Run over an asset that was already cut properly — the body PNG, for one — the flood
// walks straight through the chrome oval and the lid and hollows them out. Area alone
// cannot tell that apart from legitimate block removal (the wings shed a comparable
// share), so the safeguard is this number plus a named pipeline, not a threshold.
// Eyeball the result.
var clearedOpaque = 0, wasOpaque = 0
for p in 0..<(width * height) {
    let opaque = pixels[p * 4 + 3] > 250
    if opaque { wasOpaque += 1 }
    if background[p] && opaque { clearedOpaque += 1 }
}
let bite = wasOpaque == 0 ? 0 : Double(clearedOpaque) / Double(wasOpaque) * 100

// Clear the backing, then soften the one-pixel boundary it leaves so the cut edge
// does not alias against the sky.
for p in 0..<(width * height) where background[p] {
    let i = p * 4
    pixels[i] = 0; pixels[i + 1] = 0; pixels[i + 2] = 0; pixels[i + 3] = 0
}
var feathered = pixels
for y in 1..<(height - 1) { for x in 1..<(width - 1) {
    let p = y * width + x
    guard !background[p], pixels[p * 4 + 3] > 200 else { continue }
    var exposed = 0
    for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] where background[(y + dy) * width + x + dx] {
        exposed += 1
    }
    guard exposed > 0 else { continue }
    // The buffer is premultiplied, so the colour has to come down with the alpha.
    // Lowering alpha alone leaves RGB greater than alpha and renders as a bright fringe.
    let alpha = exposed >= 2 ? 150 : 215
    let i = p * 4
    for channel in 0..<3 { feathered[i + channel] = UInt8(Int(pixels[i + channel]) * alpha / 255) }
    feathered[i + 3] = UInt8(alpha)
}}

let cleared = background.reduce(0) { $0 + ($1 ? 1 : 0) }
guard let out = CGContext(data: &feathered, width: width, height: height,
                          bitsPerComponent: 8, bytesPerRow: width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let image = out.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
    exit(1)
}
try png.write(to: URL(fileURLWithPath: arguments[2]))
print(String(format: "%@ -> %@   cleared %.0f%% of the image, %.0f%% of its solid pixels",
             (arguments[1] as NSString).lastPathComponent,
             (arguments[2] as NSString).lastPathComponent,
             Double(cleared) / Double(width * height) * 100, bite))
