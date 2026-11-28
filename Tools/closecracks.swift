import AppKit

// Closes thin transparent *seams* running through the middle of delivered artwork.
//
// The third and last of the repairs the pack needs, and the one that is easiest to
// mistake for the other two:
//
//   cleanassets  removes an opaque backing rectangle behind a cutout.
//   fillholes    closes transparent regions the image border cannot reach.
//   closecracks  closes thin part-transparent seams that the border CAN reach.
//
// The body's chrome side plate is outlined by a one-to-three pixel seam where it meets
// the olive shell, and there is another along the top of the shell under the lid. The
// key that cut the artwork caught the dark lines the illustrator drew between panels.
// In flight the sky shows through them, so the plate reads as floating slightly off the
// body rather than being set into it.
//
// `fillholes` cannot see these and should not be changed to: it looks for transparency
// the border cannot reach, and every one of these seams runs out to the silhouette at
// one end or both, so the background flood reaches straight down them. It also only
// considers alpha under 40, and a keyed antialiased line lands anywhere in the range.
//
// A crack is found geometrically instead: a pixel is inside the artwork if rays cast
// from it strike solid pixels on *both* sides in at least three of the four axes. A
// seam is thin, so the axes crossing it are bracketed even when the axis running along
// it escapes. A pixel on the real silhouette brackets nothing, because the outward half
// of every axis leaves the shape — which is what keeps the outline from being welded
// shut.
//
// Colour is recovered rather than invented: a seam pixel that has kept some alpha still
// carries the artwork's own colour, premultiplied and so darkened, and un-premultiplying
// restores it. Only pixels too faint for that to be stable take the average of their
// solid neighbours.
//
//   swiftc -O -o closecracks Tools/closecracks.swift
//   ./closecracks in.png out.png [--report]

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    FileHandle.standardError.write(Data("usage: closecracks <in.png> <out.png> [--report]\n".utf8))
    exit(2)
}
let reportOnly = arguments.contains("--report")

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

/// Anything below this is a candidate. Antialiasing along a genuine outline sits here
/// too, which is why the geometric test below has to do the deciding.
let solidAlpha: UInt8 = 245
/// How far a ray looks for solid artwork. Wider than the seams (one to three pixels)
/// and far narrower than any real gap in the shape.
let reach = 10

@inline(__always) func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * width + x) * 4 + 3] }
@inline(__always) func isSolid(_ x: Int, _ y: Int) -> Bool { alpha(x, y) >= solidAlpha }

/// Does a ray from `x, y` hit solid artwork within `reach`?
func strikes(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int) -> Bool {
    var cx = x, cy = y
    for _ in 1...reach {
        cx += dx; cy += dy
        guard cx >= 0, cx < width, cy >= 0, cy < height else { return false }
        if isSolid(cx, cy) { return true }
    }
    return false
}

let axes = [(1, 0), (0, 1), (1, 1), (1, -1)]

func findCracks() -> ([Bool], Int) {
    var found = [Bool](repeating: false, count: width * height)
    var count = 0
    for y in 0..<height {
        for x in 0..<width where !isSolid(x, y) {
            var bracketed = 0
            for (dx, dy) in axes where strikes(x, y, dx, dy) && strikes(x, y, -dx, -dy) {
                bracketed += 1
            }
            if bracketed >= 3 {
                found[y * width + x] = true
                count += 1
            }
        }
    }
    return (found, count)
}

if reportOnly {
    let (_, count) = findCracks()
    print(String(format: "%@   %d x %d, %d crack px (%.3f%% of image)",
                 (arguments[1] as NSString).lastPathComponent, width, height,
                 count, 100.0 * Double(count) / Double(width * height)))
    exit(0)
}

// Swept repeatedly, because filling a seam changes the geometry that finds one.
//
// A seam runs out to the silhouette at its ends, and there the outward half of most axes
// leaves the shape, so the end pixels do not bracket and survive the first sweep as a
// dotted tail. Once the middle is solid those same pixels are enclosed and the next
// sweep takes them. The seam zips shut from the middle outward over a few passes and
// then the count goes to zero, which is the stopping condition — the cap is only a
// backstop. It cannot eat the outline: a pixel outside the silhouette has open
// background on three axes no matter how much seam has been filled behind it.
var recovered = 0, inpainted = 0
var sweep = 0
var perSweep: [Int] = []

while sweep < 8 {
    sweep += 1
    var (crack, crackCount) = findCracks()
    if crackCount == 0 { break }
    perSweep.append(crackCount)

    // Pixels with enough alpha left to trust keep their own colour, un-premultiplied.
    var needsColour: [Int] = []
    for p in 0..<(width * height) where crack[p] {
        let a = Int(pixels[p * 4 + 3])
        if a >= 60 {
            for c in 0..<3 {
                pixels[p * 4 + c] = UInt8(min(255, Int(pixels[p * 4 + c]) * 255 / a))
            }
            pixels[p * 4 + 3] = 255
            crack[p] = false
            recovered += 1
        } else {
            needsColour.append(p)
        }
    }

    // The rest take the colour of the *nearest* solid pixel, by breadth-first search out
    // from every solid pixel at once.
    //
    // Not the average of their solid neighbours, which is what `fillholes` does and what
    // was tried first. Averaging is right for a hole, where the surroundings are one
    // material. A seam has different materials on its two sides — chrome one way, olive
    // the other — and averaging across it blends them, ring by ring, into a stippled
    // dotted line down the join that is more distracting than the gap was. Nearest-source
    // carries each side's own colour in to meet in the middle, which is the join the
    // illustrator drew.
    guard !needsColour.isEmpty else { continue }
    var queue: [Int] = []
    var head = 0
    for p in 0..<(width * height) where !crack[p] && pixels[p * 4 + 3] >= 200 {
        queue.append(p)
    }
    while head < queue.count {
        let p = queue[head]
        head += 1
        let x = p % width, y = p / width
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let nx = x + dx, ny = y + dy
            guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
            let q = ny * width + nx
            guard crack[q] else { continue }
            pixels[q * 4] = pixels[p * 4]
            pixels[q * 4 + 1] = pixels[p * 4 + 1]
            pixels[q * 4 + 2] = pixels[p * 4 + 2]
            pixels[q * 4 + 3] = 255
            crack[q] = false
            inpainted += 1
            queue.append(q)
        }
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
print("""
\((arguments[1] as NSString).lastPathComponent) -> \((arguments[2] as NSString).lastPathComponent)
  closed \(recovered + inpainted) seam px (\(recovered) recovered, \(inpainted) inpainted)
  per sweep: \(perSweep.map(String.init).joined(separator: ", "))
""")
