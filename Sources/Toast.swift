import AppKit
import SpriteKit

/// A slice of toast. Either ejected from a toaster's slot or spawned on its own —
/// once airborne it is just another flyer crossing the sky on the shared diagonal.
///
/// Drawn as a flat slab seen from above at an angle, matching the original. Slabs
/// are never rotated as sprites: they all hold the same isometric orientation, and
/// turning one in the plane of the screen reads as a glitch rather than a tumble.
///
/// The one exception is a real one. Now and then the `Sky` has a single slice turn a
/// somersault, and that is the slab itself turned end over end in three dimensions
/// and redrawn on the shared projection for each step — see `ToastTumble`.
///
/// The node is a container the scene places on the flight path; the slab inside
/// carries the ejection pop, so the two never write the same `position`.
final class Toast: SKNode {
    static let golden = makeToastSprite(burnt: false)
    static let burnt = makeToastSprite(burnt: true)

    static var artSize: CGSize { golden.size }

    private let slab: SKSpriteNode
    private let isBurnt: Bool

    /// - Parameter burnt: every so often one comes out of the toaster forgotten. The
    ///   `Sky` decides which, so every display draws the same slice.
    init(scaleFactor: CGFloat, haze: CGFloat, burnt: Bool = false) {
        slab = (burnt ? Toast.burnt : Toast.golden).makeNode()
        isBurnt = burnt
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

    /// How far round its somersault the slab is, in radians, or nil when flying flat.
    /// Set by the scene every frame, from the `Flyer`.
    var tumble: CGFloat? {
        didSet {
            // Nearly every slice never flips, and the frames are not built until one does.
            if tumble == nil, shownStep == 0 { return }
            let frames = isBurnt ? ToastTumble.burnt : ToastTumble.golden
            // The slab looks the same after half a turn, so the frames cover half.
            let step = tumble.map { Int(($0 / .pi * CGFloat(frames.count)).rounded()) % frames.count } ?? 0
            guard step != shownStep else { return }
            shownStep = step
            // Step zero is flat, and flat is the ordinary sprite.
            let sprite = step == 0 ? (isBurnt ? Toast.burnt : Toast.golden) : frames[step]
            slab.texture = sprite.texture
            slab.size = sprite.size
        }
    }

    private var shownStep = 0
}

/// The somersault: the slab turned end over end about its depth axis, one sprite per
/// step of half a turn. Built on first use, since most runs go a while without one.
enum ToastTumble {
    static let steps = 30
    static let golden = (0..<steps).map { makeToastSprite(burnt: false, turned: CGFloat($0) / CGFloat(steps) * .pi) }
    static let burnt = (0..<steps).map { makeToastSprite(burnt: true, turned: CGFloat($0) / CGFloat(steps) * .pi) }
}

/// The slab at some angle of its somersault.
///
/// A box is convex, so the faces turned toward the camera never overlap and can be
/// drawn in any order; the rest are simply skipped. The camera's direction falls out
/// of the projection: it is the one direction `Isometric.point` flattens to nothing.
private func makeToastSprite(burnt: Bool, turned angle: CGFloat) -> ProceduralSprite {
    let half: CGFloat = 32
    let thickness: CGFloat = 11
    // The slab's centre lands where it does in the flat sprite, measured from the
    // middle of the canvas, so swapping one for the other does not move the slice.
    let width: CGFloat = 104, height: CGFloat = 112
    let iso = Isometric(origin: CGPoint(x: width / 2, y: height / 2 - 1.2))

    let pale: NSColor = burnt ? .rgb(220, 166, 80) : .rgb(251, 229, 170)
    let toasted: NSColor = burnt ? .rgb(150, 88, 28) : .rgb(226, 170, 74)
    let scorch: NSColor = burnt ? .rgb(86, 44, 12) : .rgb(178, 116, 30)
    let frontEdge: NSColor = burnt ? .rgb(150, 78, 20) : .rgb(206, 132, 34)
    let leftEdge: NSColor = burnt ? .rgb(96, 46, 12) : .rgb(150, 90, 22)
    let rim: NSColor = burnt ? .rgb(58, 26, 6) : .rgb(140, 82, 18)

    typealias V = (x: CGFloat, y: CGFloat, z: CGFloat)
    let ca = cos(angle), sa = sin(angle)
    /// Slab coordinates, origin at its centre, to the sky's after the turn.
    func turn(_ v: V) -> V { (v.x * ca + v.z * sa, v.y, -v.x * sa + v.z * ca) }
    func project(_ v: V) -> CGPoint { let w = turn(v); return iso.point(w.x, w.y, w.z) }
    let toCamera: V = (-sin(Isometric.yaw) * cos(Isometric.pitch),
                       -cos(Isometric.yaw) * cos(Isometric.pitch),
                       sin(Isometric.pitch))

    let h = half, t = thickness / 2
    // Each face: outward normal, then two in-plane axes with their half extents.
    let faces: [(n: V, u: V, a: CGFloat, v: V, b: CGFloat, broad: Bool)] = [
        ((0, 0, 1), (1, 0, 0), h, (0, 1, 0), h, true),
        ((0, 0, -1), (1, 0, 0), h, (0, 1, 0), h, true),
        ((0, -1, 0), (1, 0, 0), h, (0, 0, 1), t, false),
        ((0, 1, 0), (1, 0, 0), h, (0, 0, 1), t, false),
        ((-1, 0, 0), (0, 1, 0), h, (0, 0, 1), t, false),
        ((1, 0, 0), (0, 1, 0), h, (0, 0, 1), t, false),
    ]

    return makeProceduralSprite(width: width, height: height) { ctx in
        for face in faces {
            let n = turn(face.n)
            let facing = n.x * toCamera.x + n.y * toCamera.y + n.z * toCamera.z
            guard facing > 0.02 else { continue }

            func corner(_ i: CGFloat, _ j: CGFloat) -> CGPoint {
                project((face.n.x * (face.broad ? t : h) + face.u.x * face.a * i + face.v.x * face.b * j,
                         face.n.y * h + face.u.y * face.a * i + face.v.y * face.b * j,
                         face.n.z * (face.broad ? t : h) + face.u.z * face.a * i + face.v.z * face.b * j))
            }
            let path = roundedPolygon([corner(-1, -1), corner(1, -1), corner(1, 1), corner(-1, 1)],
                                      radius: face.broad ? 12 : 4)
            // How far the face is turned up toward the sky's light.
            let lit = max(0, n.z)

            if face.broad {
                fill(ctx, path: path, color: pale)
                // The heat pattern is circular on the bread, so it is drawn in the
                // face's own plane: the projection is affine, and so is this.
                let centre = corner(0, 0), along = corner(1, 0), across = corner(0, 1)
                ctx.saveGState()
                ctx.addPath(path)
                ctx.clip()
                ctx.concatenate(CGAffineTransform(a: (along.x - centre.x) / h, b: (along.y - centre.y) / h,
                                                  c: (across.x - centre.x) / h, d: (across.y - centre.y) / h,
                                                  tx: centre.x, ty: centre.y))
                if let space = CGColorSpace(name: CGColorSpace.sRGB),
                   let gradient = CGGradient(colorsSpace: space,
                                             colors: [scorch.cgColor, toasted.cgColor, pale.cgColor] as CFArray,
                                             locations: [0, 0.34, 0.9]) {
                    ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0,
                                           endCenter: .zero, endRadius: h * 1.3, options: [])
                }
                ctx.restoreGState()
                // A face turned away from the light falls into shade.
                fill(ctx, path: path, color: .rgb(40, 18, 0, 0.3 * (1 - lit)))
            } else if face.n.y != 0 {
                // The long edges only spin in their own plane; their light is constant.
                fill(ctx, path: path, color: frontEdge)
            } else {
                fill(ctx, path: path, color: leftEdge.blended(withFraction: lit, of: frontEdge) ?? leftEdge)
            }
            stroke(ctx, path: path, color: rim, width: face.broad ? 1.8 : 1.6)
        }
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
