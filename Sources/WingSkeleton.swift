import AppKit
import simd

/// A bird wingbeat: the timing and joint angles, with no rendering attached.
///
/// Everything here is a smooth, periodic function of one stroke phase. That is the
/// whole design rule: a wing is a chain of masses driven from the shoulder, and
/// nothing in it starts or stops on a frame boundary. What makes it read as a wing
/// rather than a hinged plate, in order of how much each matters:
///
/// 1. **The stroke travels outward as a wave.** The shoulder leads; the forearm
///    follows a little later and the hand later still (`elbowLag`, `wristLag`). So
///    through the downstroke the tip is still high and the wing bows upward under its
///    load, and through the upstroke the hand trails below the arm. A rigid wing
///    reverses everywhere at once, which is the windscreen-wiper look — and, seen from
///    the toaster's side-on camera, it also turns edge-on everywhere at once. With the
///    lag the arm and the hand cross the line of sight at different moments, so there
///    is always some wing showing.
/// 2. **The wing folds in a Z on the upstroke.** Humerus back, forearm forward, hand
///    back, all coupled off one `spread` value, as the real linkage is. Span shortens
///    and the primaries sweep aft without the wrist leaving the leading edge. Bending
///    every joint the same way instead curls the wing into a hook.
/// 3. **It twists along its length.** Leading edge down on the downstroke (pronation),
///    up on the recovery (supination), more at the hand than at the arm.
/// 4. **The stroke plane is tilted.** Down-and-forward, up-and-back, with the sweep
///    slightly out of step so the tip draws a loop rather than a line.
/// 5. **The downstroke takes longer than the upstroke**, through a smooth warp of
///    phase against time rather than two straight segments joined at a corner.
struct WingBeat: Hashable {
    var period: TimeInterval = 0.40
    /// Share of wall-clock time the downstroke gets. It is the power stroke and takes
    /// longer than the recovery; an even split reads as a windscreen wiper.
    var downstrokeFraction: CGFloat = 0.58

    var dihedralMin: CGFloat = -0.50, dihedralMax: CGFloat = 0.60
    var sweepMin: CGFloat = -0.20, sweepMax: CGFloat = 0.30
    /// How far ahead of the bottom of the stroke the wing is furthest forward. Positive
    /// puts the downstroke's path ahead of the upstroke's, which is the loop a real
    /// wingtip draws: it reaches forward while loaded and comes back folded and swept.
    var sweepLead: CGFloat = 0.55

    /// Joint angles in the wing's own plane, positive toward the tail. Extended is not
    /// straight: a spread wing keeps a shallow Z, and that is what gives the leading
    /// edge its bend at the wrist.
    var shoulderFolded: CGFloat = 0.80, shoulderExtended: CGFloat = 0.10
    var elbowFolded: CGFloat = -1.30, elbowExtended: CGFloat = -0.18
    var wristFolded: CGFloat = 1.45, wristExtended: CGFloat = 0.16
    /// How far toward fully folded the wing goes at mid-upstroke. Cruising flight
    /// flexes the wing, it does not close it; 1 is a wing tucked against the body.
    var foldDepth: CGFloat = 0.60
    /// The fold begins this much phase before the bottom of the stroke, so the wing is
    /// already giving as it turns round instead of snapping shut at the reversal.
    var foldLead: CGFloat = 0.50

    /// Phase by which the forearm and the hand trail the shoulder's stroke.
    var elbowLag: CGFloat = 0.30, wristLag: CGFloat = 0.85
    /// Peak twist about the span, radians, at the arm and added again at the hand.
    var armTwist: CGFloat = 0.10, handTwist: CGFloat = 0.16
    /// The hand's twist the other way on the recovery. Much larger than the
    /// downstroke's, as it is in life: the loaded wing only trims its angle to the air,
    /// while the unloaded hand rolls right over to slip back up edge-first. From the
    /// toaster's camera this is also what turns the folded wing's underside to the eye
    /// early in the upstroke, instead of leaving it a blade until the top.
    var handSupination: CGFloat = 0.55
    /// How far the feather tips bow out of the wing's plane under load, as a fraction
    /// of their length, and how far behind the shoulder they run.
    var featherCurl: CGFloat = 0.16, featherLag: CGFloat = 1.20

    struct Pose {
        let dihedral: CGFloat
        let sweep: CGFloat
        /// 0 folded, 1 fully extended.
        let spread: CGFloat
        let shoulderBend: CGFloat
        let elbowBend: CGFloat
        let wristBend: CGFloat
        /// Out-of-plane flex at the joint: how far the next bone sits above the line of
        /// the one before it. This is the travelling wave.
        let elbowLift: CGFloat
        let wristLift: CGFloat
        /// Twist about the bone, positive leading-edge-down.
        let armTwist: CGFloat
        let handTwist: CGFloat
        /// Feather tip bow, as a fraction of feather length, toward the upper surface.
        let featherCurl: CGFloat
        /// In-plane turn of the forearm and the hand away from their extended
        /// attitude, counter-clockwise from above. The feathers use these to stay one
        /// fan across the wrist while the bones under them fold.
        let forearmTurn: CGFloat
        let handTurn: CGFloat
    }

    /// Time to stroke phase. Phase 0 is the top of the stroke; pi is the bottom.
    ///
    /// The warp is `f = phase/2pi + c(1 - cos phase)/2`, inverted. It is smooth
    /// everywhere and periodic, so angular velocity never steps. The earlier form —
    /// two straight segments meeting at the reversals — is continuous in phase but
    /// not in rate, and every curve that is not flat at the reversal (sweep, the lagged
    /// joints) inherited a visible kick there twice a beat.
    func phase(atCycleFraction t: CGFloat) -> CGFloat {
        let f = Double(t - floor(t))
        let c = max(-0.3, min(0.3, Double(downstrokeFraction) - 0.5))
        var theta = 2 * Double.pi * f
        for _ in 0..<12 {
            let value = theta / (2 * .pi) + c * (1 - cos(theta)) / 2 - f
            let slope = 1 / (2 * .pi) + c * sin(theta) / 2
            theta -= value / slope
        }
        return CGFloat(max(0, min(2 * Double.pi, theta)))
    }

    /// The shoulder's stroke: a plain sinusoid, top at phase 0.
    private func stroke(_ phase: CGFloat) -> CGFloat {
        dihedralMin + (dihedralMax - dihedralMin) * (1 + cos(phase)) / 2
    }

    /// 1 extended, dipping toward `1 - foldDepth` at mid-upstroke.
    ///
    /// Held extended through the downstroke — a wing that eases in and out all the way
    /// round never looks like it is pushing against anything — then one smooth dip that
    /// starts just before the bottom and is fully recovered at the top.
    private func spread(_ phase: CGFloat) -> CGFloat {
        let twoPi = 2 * CGFloat.pi
        let p = phase - twoPi * floor(phase / twoPi)
        let start = CGFloat.pi - foldLead
        guard p > start else { return 1 }
        let u = (p - start) / (twoPi - start)
        let bump = sin(.pi * u)
        return 1 - foldDepth * bump * bump
    }

    /// `handTwist` at mid-downstroke, `-handSupination` at mid-upstroke, and smooth in
    /// between — a sine carrying the average of the two, plus a sine-squared term that
    /// makes up the difference without putting a corner at the reversals.
    private func handRoll(_ phase: CGFloat) -> CGFloat {
        let s = sin(phase)
        return (handTwist + handSupination) / 2 * s - (handSupination - handTwist) / 2 * s * s
    }

    func pose(atPhase phase: CGFloat) -> Pose {
        let spread = spread(phase)
        let fold = 1 - spread
        let shoulder = shoulderExtended + (shoulderFolded - shoulderExtended) * fold
        let elbow = elbowExtended + (elbowFolded - elbowExtended) * fold
        let wrist = wristExtended + (wristFolded - wristExtended) * fold

        let arm = stroke(phase)
        let fore = stroke(phase - elbowLag)
        let hand = stroke(phase - wristLag)

        let sweepMid = (sweepMin + sweepMax) / 2, sweepAmp = (sweepMax - sweepMin) / 2
        let forearmTurn = -(shoulder + elbow) + (shoulderExtended + elbowExtended)
        let handTurn = forearmTurn - (wrist - wristExtended)
        return Pose(dihedral: arm,
                    sweep: sweepMid - sweepAmp * cos(phase + sweepLead),
                    spread: spread,
                    shoulderBend: shoulder, elbowBend: elbow, wristBend: wrist,
                    elbowLift: fore - arm, wristLift: hand - fore,
                    armTwist: armTwist * sin(phase - elbowLag),
                    handTwist: handRoll(phase - wristLag),
                    featherCurl: featherCurl * sin(phase - featherLag),
                    forearmTurn: forearmTurn, handTurn: handTurn)
    }
}

/// Shoulder → elbow → wrist → tip, solved in three dimensions.
///
/// The joints are genuinely 3D rather than a 2D chain with foreshortening faked onto
/// it. That matters for two reasons: dihedral and sweep act on different axes, so the
/// wingtip opens a real loop instead of collapsing to an arc (summing them into one
/// screen-plane rotation is the classic way to lose it); and the rig can then be
/// viewed from any angle, which is what lets it be matched to the toaster's own
/// three-quarter view rather than guessed at.
///
/// Body frame: **x** runs out along the span, **y** forward, **z** up.
struct WingChain: Hashable {
    var upperArm: Double = 80
    var forearm: Double = 72
    var hand: Double = 90

    /// How the wing is feathered. A property rather than a constant because span and
    /// chord together decide whether the wing reads as a wing at all: the default is a
    /// bird's high-aspect shape, which foreshortens into a blade at the toaster's
    /// viewpoint no matter how the mount is angled.
    var primaryPlumage: Plumage = .primaries
    var secondaryPlumage: Plumage = .secondaries

    /// Rotation about an arbitrary axis (Rodrigues), used to turn each bone within the
    /// frame its parent leaves behind.
    static func rotation(about axis: SIMD3<Double>, _ angle: Double) -> simd_double3x3 {
        let a = simd_normalize(axis)
        let c = cos(angle), s = sin(angle)
        let t = 1 - c
        return simd_double3x3(rows: [
            SIMD3(t * a.x * a.x + c,       t * a.x * a.y - s * a.z, t * a.x * a.z + s * a.y),
            SIMD3(t * a.x * a.y + s * a.z, t * a.y * a.y + c,       t * a.y * a.z - s * a.x),
            SIMD3(t * a.x * a.z - s * a.y, t * a.y * a.z + s * a.x, t * a.z * a.z + c),
        ])
    }

    /// A feather as a thin quad: a shaft from base to tip, plus a half-width offset
    /// taken at mid-length. The offset carries the axial twist, so a feather turned
    /// edge-on collapses to its shaft — which is exactly what a real primary does on
    /// the upstroke to spill air through the wing.
    struct Feather {
        let base: SIMD3<Double>
        let tip: SIMD3<Double>
        let side: SIMD3<Double>
        /// Stored rather than derived from the ends: a loaded feather bows, so its
        /// middle does not sit on the chord between its quill and its tip.
        let mid: SIMD3<Double>
        var outline: [SIMD3<Double>] { [base, mid + side, tip, mid - side, base] }
    }

    /// Where a run of feathers sits and how it behaves. Primaries hang off the hand,
    /// secondaries off the forearm, and the two want quite different numbers.
    struct Plumage: Hashable {
        var count: Int
        /// Angle of the innermost and outermost shafts, measured from straight aft
        /// toward the wingtip. Outer primaries rake much further out than inner ones.
        var innerAngle: Double, outerAngle: Double
        var innerLength: Double, outerLength: Double
        var halfWidth: Double
        /// Rotation about each feather's own shaft at full fold.
        var maxTwist: Double
        /// Share of the wing's tip bow this rank takes. Primaries are long and free;
        /// secondaries are short and overlapped, and barely move.
        var curl: Double
        /// Standing roll of every vane about its own shaft, radians. Feathers overlap
        /// like louvres — each one's trailing edge rides over its neighbour — so they are
        /// never coplanar with the wing or with each other. Without it the whole fan
        /// lies in one plane and collapses to a line in the same instant when that plane
        /// meets the line of sight; with it each feather crosses at its own moment and
        /// the fan as a whole never does.
        var stagger: Double
        /// How far the tip droops below the bone's plane on a spread wing, as a fraction
        /// of feather length: the aft half of the aerofoil's camber. Strongest inboard,
        /// where the section is deepest; the outer primaries are nearly flat.
        var innerCamber: Double, outerCamber: Double

        static let primaries = Plumage(count: 6, innerAngle: 0.42, outerAngle: 1.22,
                                       innerLength: 104, outerLength: 158, halfWidth: 12,
                                       maxTwist: 0.60, curl: 1.0, stagger: 0.32,
                                       innerCamber: 0.13, outerCamber: 0.05)
        static let secondaries = Plumage(count: 5, innerAngle: 0.10, outerAngle: 0.38,
                                         innerLength: 86, outerLength: 108, halfWidth: 11,
                                         maxTwist: 0.30, curl: 0.35, stagger: 0.32,
                                         innerCamber: 0.17, outerCamber: 0.15)
    }

    /// The bones plus the frame each one ends in, so feathers can be hung off them.
    struct Solution {
        let joints: [SIMD3<Double>]
        let forearmFrame: simd_double3x3
        let handFrame: simd_double3x3
    }

    /// Shoulder, elbow, wrist and tip in body coordinates.
    ///
    /// Sweep turns the whole wing about the vertical; dihedral then raises it about
    /// the fore-aft axis. Each joint after that does three things in its parent's
    /// frame, in this order: folds *within the wing's plane* (about the local normal —
    /// not the world vertical, or the fold would tilt out of plane as the wing rises),
    /// flexes out of it (about the local chord, which is the travelling wave), and
    /// twists about its own bone.
    func solve(for pose: WingBeat.Pose) -> Solution {
        let normalAxis = SIMD3<Double>(0, 0, 1)
        let chordAxis = SIMD3<Double>(0, 1, 0)
        let boneAxis = SIMD3<Double>(1, 0, 0)

        var frame = WingChain.rotation(about: normalAxis, Double(pose.sweep))
        // Negated: a rotation about +y carries +x toward -z, so feeding dihedral in
        // straight puts the wing *down* at the top of the stroke and the whole beat
        // runs upside down. The same holds for the two lifts below.
        frame = frame * WingChain.rotation(about: chordAxis, -Double(pose.dihedral))

        var point = SIMD3<Double>(0, 0, 0)
        var out = [point]

        frame = frame * WingChain.rotation(about: normalAxis, -Double(pose.shoulderBend))
        point += frame * (boneAxis * upperArm)
        out.append(point)

        frame = frame * WingChain.rotation(about: normalAxis, -Double(pose.elbowBend))
        frame = frame * WingChain.rotation(about: chordAxis, -Double(pose.elbowLift))
        // +x rotation carries the leading edge up, and twist is positive nose-down.
        frame = frame * WingChain.rotation(about: boneAxis, -Double(pose.armTwist))
        let forearmFrame = frame
        point += frame * (boneAxis * forearm)
        out.append(point)

        frame = frame * WingChain.rotation(about: normalAxis, -Double(pose.wristBend))
        frame = frame * WingChain.rotation(about: chordAxis, -Double(pose.wristLift))
        frame = frame * WingChain.rotation(about: boneAxis, -Double(pose.handTwist))
        point += frame * (boneAxis * hand)
        out.append(point)

        return Solution(joints: out, forearmFrame: forearmFrame, handFrame: frame)
    }

    func joints(for pose: WingBeat.Pose) -> [SIMD3<Double>] { solve(for: pose).joints }

    /// Feathers hung along one bone.
    ///
    /// Nothing here has a clock of its own. `turn` is how far the fan should have
    /// swung in the wing's plane at this rank's inner and outer ends, relative to the
    /// extended wing; `boneTurn` is how far the bone carrying it has. The difference is
    /// taken out of each shaft's angle, so the feathers close like a hand fan — evenly,
    /// across the wrist — while the bones beneath them fold in a Z. Left rigidly on
    /// their bones the primaries swing back *through* the secondaries, which is
    /// anatomically what happens and, drawn as outlined lobes, reads as two wings.
    private func feathers(_ plumage: Plumage, from start: SIMD3<Double>,
                          to end: SIMD3<Double>, frame: simd_double3x3,
                          pose: WingBeat.Pose, boneTurn: Double,
                          turn: (inner: Double, outer: Double)) -> [Feather] {
        let fold = 1 - Double(pose.spread)
        let normal = frame * SIMD3(0, 0, 1)
        return (0..<plumage.count).map { i in
            let t = plumage.count == 1 ? 0 : Double(i) / Double(plumage.count - 1)
            let root = start + (end - start) * t

            let angle = plumage.innerAngle
                + (plumage.outerAngle - plumage.innerAngle) * t
                + (turn.inner + (turn.outer - turn.inner) * t) - boneTurn
            let shaft = frame * SIMD3(sin(angle), -cos(angle), 0)
            let length = plumage.innerLength + (plumage.outerLength - plumage.innerLength) * t

            // Twist about the shaft: the vane swings out of the wing plane, so the
            // feather narrows toward its own shaft as the fold deepens.
            // feather narrows toward its own shaft as the fold deepens. That is on top
            // of the standing louvre roll, which is there all the way round.
            let twist = plumage.stagger + fold * plumage.maxTwist * (0.4 + 0.6 * t)
            let inPlane = frame * SIMD3(cos(angle), sin(angle), 0)
            let side = (inPlane * cos(twist) + normal * sin(twist)) * plumage.halfWidth

            // The bow grows with the square of distance along the shaft, as a loaded
            // cantilever's does, so the quill stays planted and the tip does the moving.
            // Camber pulls the other way and fades as the wing folds: a spread wing is
            // an arched section, a folded one is flat so air can spill past it.
            let camber = plumage.innerCamber + (plumage.outerCamber - plumage.innerCamber) * t
            let bow = (Double(pose.featherCurl) * plumage.curl * (0.45 + 0.55 * t)
                       - camber * Double(pose.spread)) * length
            let tip = root + shaft * length + normal * bow
            let mid = root + shaft * (length * 0.55) + normal * (bow * 0.55 * 0.55)
            return Feather(base: root, tip: tip, side: side, mid: mid)
        }
    }

    /// A point a fraction of the way along a polyline, measured by arc length so
    /// stations stay evenly spread however unevenly the vertices fall.
    private static func alongPolyline(_ points: [SIMD3<Double>], _ t: Double) -> SIMD3<Double> {
        guard points.count > 1 else { return points.first ?? SIMD3(repeating: 0) }
        let spans = zip(points, points.dropFirst()).map { simd_distance($0, $1) }
        let total = spans.reduce(0, +)
        guard total > 0 else { return points[0] }
        var want = max(0, min(1, t)) * total
        for (i, span) in spans.enumerated() {
            if want <= span || i == spans.count - 1 {
                let f = span > 0 ? want / span : 0
                return points[i] + (points[i + 1] - points[i]) * min(1, f)
            }
            want -= span
        }
        return points.last!
    }

    /// The wing membrane, lofted between the leading edge and the trailing edge as a
    /// grid of `[spanStation][chordSample]`.
    ///
    /// The leading edge is the bone chain itself. The trailing edge runs from a
    /// tertial point behind the shoulder, out through the secondary tips and then the
    /// primary tips — so the surface is bounded by the feathers rather than invented
    /// separately, and it folds and fans with them for free.
    ///
    /// Camber scales with `spread`: loaded and curved through the downstroke, flat as
    /// the wing folds, which is the shape half of letting air spill through on the
    /// recovery.
    func surface(for pose: WingBeat.Pose, from solution: Solution,
                 spanSteps: Int = 16, chordSteps: Int = 6,
                 camber: Double = 0.17) -> [[SIMD3<Double>]] {
        let leading = solution.joints
        let tertial = solution.joints[0]
            + solution.forearmFrame * SIMD3(0, -1, 0) * (forearm * 0.42)
        let trailing = [tertial]
            + secondaries(for: pose, from: solution).map(\.tip)
            + primaries(for: pose, from: solution).map(\.tip)

        let lift = camber * Double(pose.spread)
        return (0...spanSteps).map { i in
            let s = Double(i) / Double(spanSteps)
            let le = WingChain.alongPolyline(leading, s)
            let te = WingChain.alongPolyline(trailing, s)
            let ahead = WingChain.alongPolyline(leading, min(1, s + 0.02))
            let behind = WingChain.alongPolyline(leading, max(0, s - 0.02))

            let chord = te - le
            let spanTangent = ahead - behind
            var normal = simd_cross(spanTangent, chord)
            let mag = simd_length(normal)
            normal = mag > 1e-6 ? normal / mag : solution.handFrame * SIMD3(0, 0, 1)
            let depth = simd_length(chord) * lift

            return (0...chordSteps).map { j in
                let c = Double(j) / Double(chordSteps)
                // Thickest lift near the front quarter, as an aerofoil sits.
                let profile = 4 * c * (1 - c) * (1.25 - 0.5 * c)
                return le + chord * c + normal * (profile * depth)
            }
        }
    }

    /// Where the fan has swung to at the wrist: halfway between the two bones that
    /// meet there, so neither rank has to jump to reach the other.
    private func wristTurn(_ pose: WingBeat.Pose) -> Double {
        Double(pose.forearmTurn + pose.handTurn) / 2
    }

    func primaries(for pose: WingBeat.Pose, from solution: Solution,
                   plumage: Plumage? = nil) -> [Feather] {
        feathers(plumage ?? primaryPlumage, from: solution.joints[2], to: solution.joints[3],
                 frame: solution.handFrame, pose: pose, boneTurn: Double(pose.handTurn),
                 turn: (wristTurn(pose), Double(pose.handTurn)))
    }

    func secondaries(for pose: WingBeat.Pose, from solution: Solution,
                     plumage: Plumage? = nil) -> [Feather] {
        // The innermost secondaries sit against the body and hardly turn at all.
        feathers(plumage ?? secondaryPlumage, from: solution.joints[1], to: solution.joints[2],
                 frame: solution.forearmFrame, pose: pose, boneTurn: Double(pose.forearmTurn),
                 turn: (Double(pose.forearmTurn) * 0.35, wristTurn(pose)))
    }
}

/// Turns body coordinates into screen points. Same form as the projection the toaster
/// artwork uses, so a wing solved here can be dropped straight onto that sprite.
struct WingView: Hashable {
    /// Turn about the vertical. This is the control that rotates the rig on the z axis.
    var yaw: Double = 0.35
    /// Height of the eye above the horizon. 0 is edge on, pi/2 is straight down.
    var pitch: Double = 0.42

    func project(_ p: SIMD3<Double>) -> CGPoint {
        let c = cos(yaw), s = sin(yaw)
        let x = p.x * c - p.y * s
        let depth = p.x * s + p.y * c
        return CGPoint(x: x, y: depth * sin(pitch) + p.z * cos(pitch))
    }

    /// How far behind the viewer a point sits, for depth ordering.
    func depth(_ p: SIMD3<Double>) -> Double {
        p.x * sin(yaw) + p.y * cos(yaw)
    }
}
