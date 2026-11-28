import AppKit
import SpriteKit
import simd

// Wireframe harness for the wingbeat rig: a bare joint chain, no surface, so the
// motion can be judged before any artwork exists. The chain is solved in 3D and then
// projected, so the whole rig can be turned on the vertical axis to check how the beat
// reads from the angle the toaster is actually drawn at.
//
//   ./wingframe             live window, driven from SKScene.update
//   ./wingframe out.png     static sheet: one cycle, the tip path, and a turntable

let output: String? = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : nil

let beat = WingBeat()
let chain = WingChain()

func joints(atCycleFraction f: CGFloat) -> [SIMD3<Double>] {
    chain.joints(for: beat.pose(atPhase: beat.phase(atCycleFraction: f)))
}

/// The far wing is the body's other side: reflected across the body's long axis in
/// **body space**, so it lands on the opposite side while "backward" stays backward.
/// Mirroring the projected image instead reverses fore and aft too, and the wing ends
/// up sweeping into the direction of travel.
func reflect(_ p: SIMD3<Double>) -> SIMD3<Double> { SIMD3(-p.x, p.y, p.z) }

/// Half the gap between the shoulders. The rig solves a wing with its shoulder at the
/// origin, so without this both wings grow from the same point and the pair reads as
/// one wing with a kink rather than two wings on a body.
var bodyHalfWidth: Double = 46

/// A wing point mounted on its shoulder: reflected for the far side, then pushed out
/// to its own shoulder socket.
func mount(_ p: SIMD3<Double>, side: Int) -> SIMD3<Double> {
    let sided = side == 0 ? p : reflect(p)
    return sided + SIMD3(side == 0 ? bodyHalfWidth : -bodyHalfWidth, 0, 0)
}

/// Both wings, as body-space point sets. `side` 0 is near, 1 is far.
func wingJoints(atCycleFraction f: CGFloat, side: Int) -> [SIMD3<Double>] {
    joints(atCycleFraction: f).map { mount($0, side: side) }
}

/// A stand-in torso: three rings of an ellipsoid spanning the shoulders, so the gap
/// reads as a body rather than as a mistake.
func torsoRings() -> [[SIMD3<Double>]] {
    let halfLength = bodyHalfWidth * 1.5, halfHeight = bodyHalfWidth * 0.78
    func ring(_ f: (Double) -> SIMD3<Double>) -> [SIMD3<Double>] {
        (0...48).map { f(Double($0) / 48 * 2 * .pi) }
    }
    return [
        ring { SIMD3(cos($0) * bodyHalfWidth, sin($0) * halfLength, 0) },
        ring { SIMD3(cos($0) * bodyHalfWidth, 0, sin($0) * halfHeight) },
        ring { SIMD3(0, cos($0) * halfLength, sin($0) * halfHeight) },
    ]
}

/// Bones and feathers for one moment in the cycle.
func plumage(atPhase phase: CGFloat) -> (bones: [SIMD3<Double>], feathers: [WingChain.Feather]) {
    let pose = beat.pose(atPhase: phase)
    let solution = chain.solve(for: pose)
    return (solution.joints,
            chain.secondaries(for: pose, from: solution)
                + chain.primaries(for: pose, from: solution))
}

// MARK: - Checks

func atPhase(_ p: CGFloat) -> WingBeat.Pose { beat.pose(atPhase: p) }

let top = atPhase(0)
let bottom = atPhase(.pi)
// Check the geometry, not just the angle. Comparing dihedral numbers passes happily
// while the rig is rendering upside down; comparing where the tip actually lands on
// screen does not.
let viewForChecks = WingView()
let tipAtTop = viewForChecks.project(chain.joints(for: top).last!)
let tipAtBottom = viewForChecks.project(chain.joints(for: bottom).last!)
let check1 = top.spread > 0.99 && tipAtTop.y > tipAtBottom.y
let d1 = String(format: "%+.2f", top.dihedral)
let s1 = String(format: "%.2f", top.spread)
let ty = String(format: "%+.0f", tipAtTop.y)
let by = String(format: "%+.0f", tipAtBottom.y)
print("1. top of stroke: dihedral \(d1) rad, spread \(s1); tip y \(ty) at top vs \(by) at bottom  "
      + (check1 ? "OK extended, and the tip really is higher" : "FAIL wing is inverted"))

// Held through the loaded part of the downstroke; the fold is allowed to begin
// `foldLead` before the bottom, so the wing is already giving as it turns round.
let downSpread = stride(from: CGFloat(0), to: .pi - beat.foldLead, by: 0.05).map { atPhase($0).spread }
let downVariation = (downSpread.max() ?? 0) - (downSpread.min() ?? 0)
let v2 = String(format: "%.4f", downVariation)
print("2. downstroke spread variation: \(v2)  "
      + (downVariation < 0.001 ? "OK elbow and wrist hold still" : "FAIL they move"))

let upSpread = stride(from: CGFloat.pi, through: 2 * .pi, by: 0.05).map { atPhase($0).spread }
// A cruising wing flexes on the recovery, it does not close: `1 - foldDepth`, not 0.
let folds = (upSpread.min() ?? 1) < 0.7 && (upSpread.last ?? 0) > 0.99
let downSeconds = beat.period * Double(beat.downstrokeFraction)
let upSeconds = beat.period - downSeconds
let lo3 = String(format: "%.2f", upSpread.min() ?? 1)
let hi3 = String(format: "%.2f", upSpread.last ?? 0)
let dn3 = String(format: "%.0f", downSeconds * 1000)
let up3 = String(format: "%.0f", upSeconds * 1000)
print("3. upstroke folds to \(lo3), recovers to \(hi3);  down \(dn3)ms vs up \(up3)ms  "
      + (folds && upSeconds < downSeconds ? "OK" : "FAIL"))

/// Area the tip path encloses once projected. A flat arc encloses nothing.
func tipOpenness(_ view: WingView) -> (CGFloat, [CGPoint]) {
    let trace = (0..<240).map { view.project(joints(atCycleFraction: CGFloat($0) / 240).last!) }
    var area: CGFloat = 0
    for i in 0..<trace.count {
        let a = trace[i], b = trace[(i + 1) % trace.count]
        area += a.x * b.y - b.x * a.y
    }
    area = abs(area) / 2
    let span = trace.map(\.x).max()! - trace.map(\.x).min()!
    let rise = trace.map(\.y).max()! - trace.map(\.y).min()!
    return (area / max(1, span * rise), trace)
}

let defaultView = WingView()
let (openness, _) = tipOpenness(defaultView)
let op4 = String(format: "%.3f", openness)
let yaw4 = String(format: "%.0f", defaultView.yaw * 180 / .pi)
print("4. tip trace openness \(op4) at yaw \(yaw4)°  "
      + (openness > 0.05 ? "OK a loop, not a line" : "FAIL collapsed to a line"))

/// Angle between the innermost and outermost primary shafts. This isolates the fan
/// opening; measuring the distance between tips instead also picks up the fold moving
/// the whole hand, which swamps it.
func primarySplay(atPhase phase: CGFloat) -> Double {
    let pose = beat.pose(atPhase: phase)
    let quills = chain.primaries(for: pose, from: chain.solve(for: pose))
    let first = simd_normalize(quills.first!.tip - quills.first!.base)
    let last = simd_normalize(quills.last!.tip - quills.last!.base)
    return acos(max(-1, min(1, simd_dot(first, last))))
}

/// Vane width *as drawn*. `simd_length(side)` cannot answer this — rotating a vector
/// never changes its length, only what the projection makes of it.
func primaryVaneWidth(atPhase phase: CGFloat, view: WingView) -> Double {
    let pose = beat.pose(atPhase: phase)
    let quill = chain.primaries(for: pose, from: chain.solve(for: pose)).last!
    let a = view.project(quill.mid + quill.side)
    let b = view.project(quill.mid - quill.side)
    return Double(hypot(a.x - b.x, a.y - b.y))
}

let sealedSplay = primarySplay(atPhase: 0.6)
let fannedSplay = primarySplay(atPhase: 1.5 * .pi)
let g5 = String(format: "%.0f", sealedSplay * 180 / .pi)
let f5 = String(format: "%.0f", fannedSplay * 180 / .pi)
let r5 = String(format: "%.2f", fannedSplay / sealedSplay)
// The fan *closes* as the wing folds, the way a hand fan does. It used to be made to
// flare instead, which is backwards.
print("5. primary splay: \(g5)° spread on the downstroke, \(f5)° folded on the upstroke (x\(r5))  "
      + (fannedSplay < sealedSplay * 0.85 ? "OK the fan closes" : "FAIL fan does not close"))

// Twist measured against the wing itself, not against the camera. A vane rotating
// about its shaft reads thin from some directions and full from others, and the wing's
// own rotation already swings a *fixed* vane through edge-on during the downstroke —
// so projected width cannot separate the two. The tilt of the vane out of the wing
// plane can, and it is what "the feather rotates about its own axis" actually means.
func primaryVaneTilt(atPhase phase: CGFloat) -> Double {
    let pose = beat.pose(atPhase: phase)
    let solution = chain.solve(for: pose)
    let normal = solution.handFrame * SIMD3<Double>(0, 0, 1)
    let quill = chain.primaries(for: pose, from: solution).last!
    return abs(asin(max(-1, min(1, simd_dot(simd_normalize(quill.side), normal))))) * 180 / .pi
}

let downTilt = stride(from: CGFloat(0), to: .pi, by: 0.05).map(primaryVaneTilt).max() ?? 0
let upTilt = stride(from: CGFloat.pi, through: 2 * .pi, by: 0.05).map(primaryVaneTilt).max() ?? 0
let t6a = String(format: "%.0f", downTilt)
let t6b = String(format: "%.0f", upTilt)
print("6. outer primary vane tilts \(t6a)° out of the wing plane on the downstroke, \(t6b)° on "
      + "the upstroke  " + (upTilt > downTilt + 12 ? "OK a standing louvre roll, and more as it folds" : "FAIL"))

/// How far the membrane bows off the flat chord line, as a fraction of chord.
func camberDepth(atPhase phase: CGFloat) -> Double {
    let pose = beat.pose(atPhase: phase)
    let solution = chain.solve(for: pose)
    let grid = chain.surface(for: pose, from: solution)
    let station = grid[grid.count / 2]
    let le = station.first!, te = station.last!
    let chord = simd_length(te - le)
    guard chord > 0 else { return 0 }
    let bow = station.map { point -> Double in
        let t = simd_dot(point - le, te - le) / (chord * chord)
        return simd_distance(point, le + (te - le) * t)
    }.max() ?? 0
    return bow / chord
}

let loaded = camberDepth(atPhase: 0.6)
let folded = camberDepth(atPhase: 1.5 * .pi)
let c7a = String(format: "%.3f", loaded)
let c7b = String(format: "%.3f", folded)
print("7. mid-span camber: \(c7a) of chord loaded on the downstroke, \(c7b) folded on the "
      + "upstroke  " + (loaded > 0.04 && folded < loaded * 0.6
                        ? "OK cambered under load, flat as it folds" : "FAIL"))

// The two wings are one animal: they must rise and fall together and differ only in
// which side of the body they occupy. If the reflection is done in screen space
// instead, this is where it shows up.
let nearTipTop = wingJoints(atCycleFraction: 0, side: 0).last!
let farTipTop = wingJoints(atCycleFraction: 0, side: 1).last!
let nearTipBottom = wingJoints(atCycleFraction: 0.58, side: 0).last!
let farTipBottom = wingJoints(atCycleFraction: 0.58, side: 1).last!
let heightsMatch = abs(nearTipTop.z - farTipTop.z) < 0.01
    && abs(nearTipBottom.z - farTipBottom.z) < 0.01
let sidesOppose = nearTipTop.x * farTipTop.x < 0
let aheadMatch = abs(nearTipTop.y - farTipTop.y) < 0.01
let z8 = String(format: "%+.0f", nearTipTop.z)
let x8n = String(format: "%+.0f", nearTipTop.x)
let x8f = String(format: "%+.0f", farTipTop.x)
print("8. at the top of the stroke both tips sit at z \(z8), x \(x8n) and \(x8f)  "
      + (heightsMatch && sidesOppose && aheadMatch
         ? "OK the pair moves together, mirrored across the body"
         : "FAIL the far wing is not a mirror of the near one"))

// MARK: - Static sheet

func renderSheet(to path: String) {
    let cols = 8, cellW = 250, cellH = 300
    // The rig is ~350 units across; the sheet cells are 250 wide.
    let fit: CGFloat = 0.42
    func fitted(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * fit, y: p.y * fit) }
    let W = cols * cellW, H = cellH * 3
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: 0.03, green: 0.04, blue: 0.05, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

    func label(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 13,
               _ colour: NSColor = .gray) {
        NSAttributedString(string: s, attributes: [.foregroundColor: colour,
            .font: NSFont(name: "Menlo", size: size)!]).draw(at: NSPoint(x: x, y: y))
    }

    func drawSurface(atCycleFraction f: CGFloat, view: WingView, at origin: CGPoint,
                     colour: NSColor, side: Int = 0) {
        let pose = beat.pose(atPhase: beat.phase(atCycleFraction: f))
        let grid = chain.surface(for: pose, from: chain.solve(for: pose))
            .map { $0.map { mount($0, side: side) }.map(view.project).map(fitted) }
        ctx.setStrokeColor(colour.cgColor)
        ctx.setLineWidth(0.9)
        for station in grid {                                  // chordwise ribs
            ctx.beginPath()
            ctx.move(to: CGPoint(x: origin.x + station[0].x, y: origin.y + station[0].y))
            for p in station.dropFirst() {
                ctx.addLine(to: CGPoint(x: origin.x + p.x, y: origin.y + p.y))
            }
            ctx.strokePath()
        }
        for j in 0..<grid[0].count {                           // spanwise stringers
            ctx.beginPath()
            ctx.move(to: CGPoint(x: origin.x + grid[0][j].x, y: origin.y + grid[0][j].y))
            for i in 1..<grid.count {
                ctx.addLine(to: CGPoint(x: origin.x + grid[i][j].x, y: origin.y + grid[i][j].y))
            }
            ctx.strokePath()
        }
    }

    func drawFeathers(atCycleFraction f: CGFloat, view: WingView, at origin: CGPoint,
                      colour: NSColor, width: CGFloat = 1.4, side: Int = 0) {
        let quills = plumage(atPhase: beat.phase(atCycleFraction: f)).feathers
        ctx.setStrokeColor(colour.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineJoin(.round)
        for quill in quills {
            let pts = quill.outline.map { mount($0, side: side) }
                .map(view.project).map(fitted)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: origin.x + pts[0].x, y: origin.y + pts[0].y))
            for p in pts.dropFirst() {
                ctx.addLine(to: CGPoint(x: origin.x + p.x, y: origin.y + p.y))
            }
            ctx.strokePath()
        }
    }

    func draw(_ points: [CGPoint], at origin: CGPoint, colour: NSColor, width: CGFloat) {
        ctx.setStrokeColor(colour.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: origin.x + points[0].x, y: origin.y + points[0].y))
        for p in points.dropFirst() {
            ctx.addLine(to: CGPoint(x: origin.x + p.x, y: origin.y + p.y))
        }
        ctx.strokePath()
        for (i, p) in points.enumerated() {
            let r: CGFloat = i == 0 ? 6 : 4
            ctx.setFillColor((i == 0 ? NSColor.orange : colour).cgColor)
            ctx.fillEllipse(in: CGRect(x: origin.x + p.x - r, y: origin.y + p.y - r,
                                       width: r * 2, height: r * 2))
        }
    }

    // Row 1: one cycle at equal steps of wall-clock time, so the bunching itself
    // shows the downstroke taking longer than the recovery.
    let row1 = CGFloat(cellH * 2)
    for i in 0..<cols {
        let f = CGFloat(i) / CGFloat(cols)
        let phase = beat.phase(atCycleFraction: f)
        let origin1 = CGPoint(x: CGFloat(i * cellW) + 125, y: row1 + 110)
        let tone: NSColor = phase < .pi ? .systemGreen : .systemTeal
        for ring in torsoRings() {
            draw(ring.map(defaultView.project).map(fitted), at: origin1,
                 colour: NSColor.darkGray.withAlphaComponent(0.55), width: 1)
        }
        // Far wing first, dimmer, so it reads as the side across the body.
        for side in [1, 0] {
            let fade: CGFloat = side == 1 ? 0.45 : 1.0
            drawSurface(atCycleFraction: f, view: defaultView, at: origin1,
                        colour: tone.withAlphaComponent(0.28 * fade), side: side)
            drawFeathers(atCycleFraction: f, view: defaultView, at: origin1,
                         colour: tone.withAlphaComponent(0.75 * fade), side: side)
            draw(wingJoints(atCycleFraction: f, side: side).map(defaultView.project).map(fitted),
                 at: origin1, colour: tone.withAlphaComponent(fade), width: side == 1 ? 2 : 3)
        }
        label(String(format: "t %.2f", f), CGFloat(i * cellW) + 14, row1 + 268)
        label(phase < .pi ? "down" : "up", CGFloat(i * cellW) + 14, row1 + 250, 12,
              phase < .pi ? .systemGreen : .systemTeal)
        let spreadText = String(format: "spread %.2f", beat.pose(atPhase: phase).spread)
        label(spreadText, CGFloat(i * cellW) + 14, row1 + 232, 11)
    }

    // Row 2: the tip path, and every pose overlaid.
    let row2 = CGFloat(cellH)
    let (op, traceRaw) = tipOpenness(defaultView)
    let trace = traceRaw.map(fitted)
    let traceOrigin = CGPoint(x: 260, y: row2 + 130)
    ctx.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.9).cgColor)
    ctx.setLineWidth(2)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: traceOrigin.x + trace[0].x, y: traceOrigin.y + trace[0].y))
    for p in trace.dropFirst() {
        ctx.addLine(to: CGPoint(x: traceOrigin.x + p.x, y: traceOrigin.y + p.y))
    }
    ctx.closePath(); ctx.strokePath()
    draw(joints(atCycleFraction: 0).map(defaultView.project).map(fitted), at: traceOrigin,
         colour: NSColor.systemGreen.withAlphaComponent(0.35), width: 2)
    label("wingtip path over one cycle", 40, row2 + 268, 14, .systemYellow)
    let opennessText = String(format: "openness %.3f  (a flat arc would be 0)", op)
    label(opennessText, 40, row2 + 248, 12)

    let stackOrigin = CGPoint(x: CGFloat(W) / 2 + 300, y: row2 + 130)
    for i in 0..<48 {
        let f = CGFloat(i) / 48
        let phase = beat.phase(atCycleFraction: f)
        draw(joints(atCycleFraction: f).map(defaultView.project).map(fitted), at: stackOrigin,
             colour: (phase < .pi ? NSColor.systemGreen : NSColor.systemTeal)
                .withAlphaComponent(0.32), width: 1.5)
    }
    label("all poses overlaid — green downstroke, teal upstroke",
          CGFloat(W) / 2 + 60, row2 + 268, 14)
    label("the arm shortens on the upstroke; that is the fold",
          CGFloat(W) / 2 + 60, row2 + 248, 12)

    // Row 3: a turntable — the same beat seen from eight angles about the vertical.
    for i in 0..<cols {
        var view = defaultView
        view.yaw = Double(i) / Double(cols) * 2 * .pi
        let origin = CGPoint(x: CGFloat(i * cellW) + 125, y: 150)
        let (o, tRaw) = tipOpenness(view)
        let t = tRaw.map(fitted)
        ctx.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(1.5)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: origin.x + t[0].x, y: origin.y + t[0].y))
        for p in t.dropFirst() { ctx.addLine(to: CGPoint(x: origin.x + p.x, y: origin.y + p.y)) }
        ctx.closePath(); ctx.strokePath()
        for ring in torsoRings() {
            draw(ring.map(view.project).map(fitted), at: origin,
                 colour: NSColor.darkGray.withAlphaComponent(0.5), width: 1)
        }
        for side in [1, 0] {
            let fade: CGFloat = side == 1 ? 0.45 : 1.0
            drawSurface(atCycleFraction: 0.18, view: view, at: origin,
                        colour: NSColor.systemGreen.withAlphaComponent(0.26 * fade), side: side)
            drawFeathers(atCycleFraction: 0.18, view: view, at: origin,
                         colour: NSColor.systemGreen.withAlphaComponent(0.7 * fade), side: side)
            draw(wingJoints(atCycleFraction: 0.18, side: side).map(view.project).map(fitted),
                 at: origin, colour: NSColor.systemGreen.withAlphaComponent(fade), width: 2.5)
        }
        label(String(format: "yaw %.0f°", view.yaw * 180 / .pi), CGFloat(i * cellW) + 14, 268)
        label(String(format: "openness %.2f", o), CGFloat(i * cellW) + 14, 250, 11)
    }
    label("turntable — the rig turned on the vertical axis", 14, 286, 14, .systemYellow)

    NSGraphicsContext.restoreGraphicsState()
    try! NSBitmapImageRep(cgImage: ctx.makeImage()!)
        .representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: path))
    print("\nwrote \(path)")
}

if let output {
    renderSheet(to: output)
    exit(0)
}

// MARK: - Live window

/// Driven from the scene clock, as the spec asks: an explicit phase clock in
/// `update(_:)` rather than SKAction, because no built-in easing can express the
/// hold-then-snap of Curve B or the uneven downstroke/upstroke split.
final class WingScene: SKScene {
    private var beat = WingBeat()
    private let chain = WingChain()
    private var camera3D = WingView()

    private let bones = SKShapeNode()
    private let membrane = SKShapeNode()
    private let quills = SKShapeNode()
    private let dots = SKShapeNode()
    private let loop = SKShapeNode()
    private let trail = SKShapeNode()
    private let ground = SKShapeNode()
    private let torso = SKShapeNode()
    private let readout = SKLabelNode(fontNamed: "Menlo")
    private let angles = SKLabelNode(fontNamed: "Menlo")
    private let help = SKLabelNode(fontNamed: "Menlo")

    private let root = SKNode()
    private var origin: TimeInterval = 0
    private var frozen = false
    private var heldFraction: CGFloat = 0
    private var recent: [CGPoint] = []
    private var spinning = false

    override func didMove(to view: SKView) {
        backgroundColor = NSColor(srgbRed: 0.03, green: 0.04, blue: 0.05, alpha: 1)
        root.position = CGPoint(x: size.width * 0.42, y: size.height * 0.52)
        addChild(root)

        ground.strokeColor = NSColor.white.withAlphaComponent(0.10)
        ground.lineWidth = 1
        root.addChild(ground)
        torso.strokeColor = NSColor.lightGray.withAlphaComponent(0.45)
        torso.lineWidth = 1.5
        root.addChild(torso)
        loop.strokeColor = NSColor.systemYellow.withAlphaComponent(0.32)
        loop.lineWidth = 1.5
        root.addChild(loop)
        trail.strokeColor = .systemYellow
        trail.lineWidth = 3
        root.addChild(trail)
        membrane.lineWidth = 1
        root.addChild(membrane)
        quills.lineWidth = 2
        quills.lineJoin = .round
        root.addChild(quills)
        bones.lineWidth = 5
        bones.lineCap = .round
        bones.lineJoin = .round
        root.addChild(bones)
        dots.strokeColor = .clear
        root.addChild(dots)

        for (label, y, size) in [(readout, CGFloat(74), CGFloat(15)),
                                 (angles, CGFloat(52), CGFloat(15)),
                                 (help, CGFloat(24), CGFloat(12.5))] {
            label.fontSize = size
            label.fontColor = size > 13 ? .lightGray : .darkGray
            label.horizontalAlignmentMode = .left
            label.position = CGPoint(x: 26, y: y)
            addChild(label)
        }
        help.text = "a/d yaw · w/x pitch · e spin · r reset · space pause · arrows speed · "
                  + "f fold · s sweep · [ ] body width · q quit"
        rebuildStatics()
    }

    /// The tip loop and the ground grid only change when the view or the beat does.
    private func rebuildStatics() {
        let path = CGMutablePath()
        for i in 0...240 {
            let f = CGFloat(i) / 240
            let p = camera3D.project(chain.joints(
                for: beat.pose(atPhase: beat.phase(atCycleFraction: f))).last!)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        loop.path = path

        // A horizon grid in the body plane, so the turn is legible.
        let grid = CGMutablePath()
        let extent = 280.0
        for i in -2...2 {
            let v = Double(i) * extent / 2
            grid.move(to: camera3D.project(SIMD3(-extent, v, 0)))
            grid.addLine(to: camera3D.project(SIMD3(extent, v, 0)))
            grid.move(to: camera3D.project(SIMD3(v, -extent, 0)))
            grid.addLine(to: camera3D.project(SIMD3(v, extent, 0)))
        }
        ground.path = grid
    }

    override func update(_ currentTime: TimeInterval) {
        if origin == 0 { origin = currentTime }
        let fraction: CGFloat
        if frozen {
            fraction = heldFraction
        } else {
            fraction = CGFloat((currentTime - origin)
                .truncatingRemainder(dividingBy: beat.period) / beat.period)
            heldFraction = fraction
        }
        if spinning {
            camera3D.yaw += 0.012
            rebuildStatics()
            recent.removeAll()
        }

        let phase = beat.phase(atCycleFraction: fraction)
        let pose = beat.pose(atPhase: phase)
        let solution = chain.solve(for: pose)
        let feathers = chain.secondaries(for: pose, from: solution)
            + chain.primaries(for: pose, from: solution)
        let grid = chain.surface(for: pose, from: solution)

        // Both wings from one solve: the far one is the same geometry reflected across
        // the body's long axis, so the pair necessarily beats together.
        let path = CGMutablePath()
        let quillPath = CGMutablePath()
        let mesh = CGMutablePath()
        var points: [CGPoint] = []
        for side in [0, 1] {
            func at(_ p: SIMD3<Double>) -> CGPoint {
                camera3D.project(mount(p, side: side))
            }
            let bonePoints = solution.joints.map(at)
            if side == 0 { points = bonePoints }
            path.addLines(between: bonePoints)
            for quill in feathers { quillPath.addLines(between: quill.outline.map(at)) }
            let projected = grid.map { $0.map(at) }
            for station in projected { mesh.addLines(between: station) }
            for j in 0..<projected[0].count { mesh.addLines(between: projected.map { $0[j] }) }
        }
        let body = CGMutablePath()
        for ring in torsoRings() { body.addLines(between: ring.map(camera3D.project)) }
        torso.path = body

        membrane.path = mesh
        quills.path = quillPath
        bones.path = path
        let colour: NSColor = phase < .pi ? .systemGreen : .systemTeal
        bones.strokeColor = colour
        quills.strokeColor = colour.withAlphaComponent(0.7)
        membrane.strokeColor = colour.withAlphaComponent(0.30)

        let marks = CGMutablePath()
        for (i, p) in points.enumerated() {
            let r: CGFloat = i == 0 ? 8 : 5
            marks.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
        dots.path = marks
        dots.fillColor = colour

        recent.append(points.last!)
        if recent.count > 90 { recent.removeFirst() }
        let tail = CGMutablePath()
        tail.addLines(between: recent)
        trail.path = tail

        readout.text = String(format: "%@  phase %.2f  spread %.2f  dihedral %+.2f  sweep %+.2f  %.0f ms/beat",
                              phase < .pi ? "DOWN" : "up", fraction, pose.spread,
                              pose.dihedral, pose.sweep, beat.period * 1000)
        angles.text = String(format: "view  yaw %.0f°  pitch %.0f°   body %.0f wide%@",
                             camera3D.yaw * 180 / .pi, camera3D.pitch * 180 / .pi,
                             bodyHalfWidth * 2, spinning ? "   (spinning)" : "")
    }

    override func keyDown(with event: NSEvent) {
        var viewChanged = true
        switch event.keyCode {
        case 0:  camera3D.yaw -= 0.08                                  // a
        case 2:  camera3D.yaw += 0.08                                  // d
        case 13: camera3D.pitch = min(1.50, camera3D.pitch + 0.06)     // w
        case 7:  camera3D.pitch = max(-0.20, camera3D.pitch - 0.06)    // x
        case 14: spinning.toggle()                                     // e
        case 15: camera3D = WingView(); spinning = false               // r
        case 49: frozen.toggle(); viewChanged = false                  // space
        case 123: beat.period = min(1.2, beat.period * 1.15); viewChanged = false
        case 124: beat.period = max(0.08, beat.period / 1.15); viewChanged = false
        case 3:                                                        // f — fold on/off
            let off = beat.elbowFolded == beat.elbowExtended
            beat.elbowFolded = off ? 1.40 : beat.elbowExtended
            beat.wristFolded = off ? 1.20 : beat.wristExtended
        case 1:                                                        // s — sweep on/off
            beat.sweepMin = beat.sweepMin == beat.sweepMax ? -0.20 : beat.sweepMax
        case 33: bodyHalfWidth = max(0, bodyHalfWidth - 6)              // [
        case 30: bodyHalfWidth = min(160, bodyHalfWidth + 6)            // ]
        case 12: NSApp.terminate(nil)                                  // q
        default: viewChanged = false
        }
        if viewChanged { rebuildStatics(); recent.removeAll() }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1160, height: 720),
                      styleMask: [.titled, .closable, .resizable],
                      backing: .buffered, defer: false)
window.title = "Wing wireframe"
let skView = SKView(frame: NSRect(x: 0, y: 0, width: 1160, height: 720))
skView.showsFPS = true
skView.autoresizingMask = [.width, .height]
window.contentView = skView
let scene = WingScene(size: CGSize(width: 1160, height: 720))
scene.scaleMode = .resizeFill
skView.presentScene(scene)
window.makeKeyAndOrderFront(nil)
window.makeFirstResponder(skView)
app.activate(ignoringOtherApps: true)
app.run()
