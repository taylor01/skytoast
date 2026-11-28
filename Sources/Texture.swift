import AppKit
import SpriteKit

/// Runtime-generated artwork, used for the toast and the stars. (The toasters come
/// from image assets instead — see `ToasterDesign`.) Each sprite is drawn once into
/// a `CGContext` at launch, converted to an `SKTexture`, and shared by every node
/// that needs it.
///
/// Textures are rasterised at `renderScale` so they stay sharp on Retina, which
/// means the texture's pixel dimensions are *larger* than the point size it should
/// be drawn at. Always build nodes through `makeNode()` so the point size is applied.
struct ProceduralSprite {
    let texture: SKTexture
    let size: CGSize

    func makeNode() -> SKSpriteNode {
        SKSpriteNode(texture: texture, size: size)
    }
}

private let renderScale: CGFloat = 2

func makeProceduralSprite(width: CGFloat, height: CGFloat,
                          _ draw: (CGContext) -> Void) -> ProceduralSprite {
    let size = CGSize(width: width, height: height)
    let pixelWidth = Int((width * renderScale).rounded())
    let pixelHeight = Int((height * renderScale).rounded())

    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil,
                              width: pixelWidth,
                              height: pixelHeight,
                              bitsPerComponent: 8,
                              bytesPerRow: 0,
                              space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return ProceduralSprite(texture: SKTexture(), size: size)
    }

    ctx.scaleBy(x: renderScale, y: renderScale)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    draw(ctx)

    guard let image = ctx.makeImage() else {
        return ProceduralSprite(texture: SKTexture(), size: size)
    }

    let texture = SKTexture(cgImage: image)
    texture.filteringMode = .linear
    return ProceduralSprite(texture: texture, size: size)
}

// MARK: - Projection

/// The axonometric projection every solid in the sky is drawn on: the object is
/// turned `yaw` about its vertical axis and then viewed from `pitch` above, so two
/// side faces and the top are all visible at once.
///
/// Object space is x along the solid's length, y across its depth, z up. Sharing one
/// basis between the toaster and the toast is what makes them look like they occupy
/// the same space; drawing each shape in its own ad-hoc perspective reads as flat,
/// however carefully the individual shape is shaded.
///
/// With this yaw and pitch the camera sits front-left-above, so the visible faces are
/// the long front (y = -depth), the short left end (x = -length) and the top. The
/// nearest vertical edge is the front-left corner.
struct Isometric {
    static let yaw: CGFloat = 0.42      // ~24 degrees about the vertical axis
    static let pitch: CGFloat = 0.52    // ~30 degrees above the horizon

    let origin: CGPoint

    func point(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CGPoint {
        let s = sin(Isometric.yaw), c = cos(Isometric.yaw)
        return CGPoint(x: origin.x + x * c - y * s,
                       y: origin.y + (x * s + y * c) * sin(Isometric.pitch)
                                   + z * cos(Isometric.pitch))
    }

    /// The outline of a box, as the hexagon it projects to.
    func boxSilhouette(halfLength: CGFloat, halfDepth: CGFloat,
                       height: CGFloat, radius: CGFloat) -> CGPath {
        let l = halfLength, d = halfDepth
        return roundedPolygon([
            point(-l, -d, 0), point(l, -d, 0), point(l, -d, height),
            point(l, d, height), point(-l, d, height), point(-l, d, 0),
        ], radius: radius)
    }
}

// MARK: - Drawing helpers

extension NSColor {
    /// 8-bit sRGB components, so the colour constants below read like hex values.
    static func rgb(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }
}

/// A closed polygon with its corners rounded off. Lets the three-quarter-view
/// shapes — which are parallelograms, not rectangles — carry the same soft edges
/// as a rounded rect.
func roundedPolygon(_ points: [CGPoint], radius: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let count = points.count
    guard count >= 3 else { return path }

    for i in 0..<count {
        let corner = points[i]
        let previous = points[(i + count - 1) % count]
        let next = points[(i + 1) % count]

        let towardPrevious = unitVector(from: corner, to: previous)
        let towardNext = unitVector(from: corner, to: next)
        // Never eat more than half of either adjoining edge.
        let r = min(radius, distance(corner, previous) / 2, distance(corner, next) / 2)

        let start = CGPoint(x: corner.x + towardPrevious.dx * r, y: corner.y + towardPrevious.dy * r)
        let end = CGPoint(x: corner.x + towardNext.dx * r, y: corner.y + towardNext.dy * r)

        if i == 0 { path.move(to: start) } else { path.addLine(to: start) }
        path.addQuadCurve(to: end, control: corner)
    }
    path.closeSubpath()
    return path
}

private func unitVector(from a: CGPoint, to b: CGPoint) -> CGVector {
    let dx = b.x - a.x, dy = b.y - a.y
    let length = max(0.0001, sqrt(dx * dx + dy * dy))
    return CGVector(dx: dx / length, dy: dy / length)
}

private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    hypot(b.x - a.x, b.y - a.y)
}

/// Fills `path` with a gradient running from `start` to `end`. The gradient extends
/// past both ends, so the axis can be pinned to one face of a shape that is larger
/// than the axis itself.
func fillLinearGradient(_ ctx: CGContext, path: CGPath,
                        colors: [NSColor], locations: [CGFloat],
                        start: CGPoint, end: CGPoint) {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let gradient = CGGradient(colorsSpace: space,
                                    colors: colors.map { $0.cgColor } as CFArray,
                                    locations: locations) else { return }
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawLinearGradient(gradient, start: start, end: end,
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

func fillRadialGradient(_ ctx: CGContext, path: CGPath,
                        colors: [NSColor], locations: [CGFloat],
                        center: CGPoint, radius: CGFloat) {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let gradient = CGGradient(colorsSpace: space,
                                    colors: colors.map { $0.cgColor } as CFArray,
                                    locations: locations) else { return }
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                           endCenter: center, endRadius: radius, options: [])
    ctx.restoreGState()
}


func stroke(_ ctx: CGContext, path: CGPath, color: NSColor, width: CGFloat) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(width)
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    ctx.strokePath()
    ctx.restoreGState()
}

func fill(_ ctx: CGContext, path: CGPath, color: NSColor) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setFillColor(color.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
}
