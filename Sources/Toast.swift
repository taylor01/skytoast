import AppKit
import SpriteKit

/// A slice of toast. Either ejected from a toaster's slot or spawned on its own —
/// once airborne it is just another flyer crossing the sky on the shared diagonal.
///
/// Drawn as a flat slab seen from above at an angle, matching the original. Slabs
/// deliberately do **not** spin: they all hold the same isometric orientation, and
/// rotating one in the plane of the screen reads as a glitch rather than a tumble.
///
/// The node is a container the scene places on the flight path; the slab inside
/// carries the ejection pop, so the two never write the same `position`.
final class Toast: SKNode {
    static let golden = makeToastSprite(burnt: false)
    static let burnt = makeToastSprite(burnt: true)

    static var artSize: CGSize { golden.size }

    private let slab: SKSpriteNode

    /// - Parameter burnt: every so often one comes out of the toaster forgotten. The
    ///   `Sky` decides which, so every display draws the same slice.
    init(scaleFactor: CGFloat, haze: CGFloat, burnt: Bool = false) {
        slab = (burnt ? Toast.burnt : Toast.golden).makeNode()
        super.init()
        setScale(scaleFactor)
        slab.color = .black
        slab.colorBlendFactor = min(0.8, haze)
        addChild(slab)
    }

    required init?(coder: NSCoder) { nil }

    /// How far the slab has popped above its flight path: the upward kick given to
    /// toast that was just launched out of a slot. Set by the scene every frame.
    var lift: CGFloat {
        get { slab.position.y }
        set { slab.position.y = newValue }
    }
}

private func makeToastSprite(burnt: Bool) -> ProceduralSprite {
    // A square slab on the shared isometric basis: the top face projects to a
    // rhombus, and the two near side faces give it its thickness. Drawing it
    // axis-aligned instead — as an upright slice or a flat rounded rect — is what
    // made the earlier versions look like stickers rather than objects.
    let iso = Isometric(origin: CGPoint(x: 50, y: 26))
    let half: CGFloat = 32
    let thickness: CGFloat = 11

    func p(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CGPoint { iso.point(x, y, z) }

    // Pale crumb at the rim, deepening to a scorched middle.
    let pale: NSColor = burnt ? .rgb(220, 166, 80) : .rgb(251, 229, 170)
    let toasted: NSColor = burnt ? .rgb(150, 88, 28) : .rgb(226, 170, 74)
    let scorch: NSColor = burnt ? .rgb(86, 44, 12) : .rgb(178, 116, 30)
    let frontEdge: NSColor = burnt ? .rgb(150, 78, 20) : .rgb(206, 132, 34)
    let leftEdge: NSColor = burnt ? .rgb(96, 46, 12) : .rgb(150, 90, 22)
    let rim: NSColor = burnt ? .rgb(58, 26, 6) : .rgb(140, 82, 18)

    return makeProceduralSprite(width: 100, height: 64) { ctx in
        let h = half, t = thickness
        let silhouette = iso.boxSilhouette(halfLength: h, halfDepth: h,
                                           height: t, radius: 11)

        ctx.saveGState()
        ctx.addPath(silhouette)
        ctx.clip()

        // Crust edges: the front catches a little light, the left end is turned away.
        fill(ctx, path: roundedPolygon([p(-h, -h, 0), p(h, -h, 0),
                                        p(h, -h, t), p(-h, -h, t)], radius: 0),
             color: frontEdge)
        fill(ctx, path: roundedPolygon([p(-h, -h, 0), p(-h, -h, t),
                                        p(-h, h, t), p(-h, h, 0)], radius: 0),
             color: leftEdge)

        // Top face: pale at the rim, browning toward the middle. The heat pattern
        // radiates from the centre outward — an evenly toasted slice, or a lighter
        // inset panel, both read as a biscuit rather than bread.
        let topFace = roundedPolygon([p(-h, -h, t), p(h, -h, t),
                                      p(h, h, t), p(-h, h, t)], radius: 12)
        fill(ctx, path: topFace, color: pale)
        fillRadialGradient(ctx, path: topFace,
                           colors: [scorch, toasted, pale],
                           locations: [0, 0.34, 0.9],
                           center: p(0, 0, t), radius: h * 1.3)

        stroke(ctx, path: topFace, color: rim, width: 1.8)
        ctx.restoreGState()

        stroke(ctx, path: silhouette, color: rim, width: 2)
    }
}
