import AppKit
import simd

/// The painted wing: Core Graphics artwork laid over the joint rig.
///
/// Split from `WingSkeleton` because the rig is the source of truth for where the wing
/// *is* and nothing here feeds back into it. Split from SpriteKit as well, and that
/// second split is load-bearing: with no view, no scene and no window server involved,
/// the artwork can be rendered straight to a PNG by `./wingsheet.sh`, which is the only
/// way it gets looked at.
///
/// **Drawn as discrete masses, not one smoothed silhouette.** The scalloped edge the
/// primaries cut is most of what identifies the shape as a wing at sprite size. The
/// previous skin ran a Catmull-Rom spline through the feather tips, which rounds exactly
/// that away and leaves a leaf. Here every feather and covert is its own closed lobe with
/// its own outline, and the spline is used only to round each lobe.
///
/// Parts are assembled already projected, as `CGPoint`s. That is not a convenience: the
/// vane breadth floor in `lobe` is a *screen-space* correction and cannot be expressed on
/// the body-space geometry it corrects.
///
/// Layer order, back to front: feathers, coverts, shoulder, spar — reversed as a whole
/// when the wing rolls its underside toward the eye, since the arm is then behind its own
/// plumage.
struct WingSkin {
    let chain: WingChain
    let view: WingView
    /// The far wing is the body's other side, so it is reflected across the body's long
    /// axis **in body space** and only then projected. Mirroring the finished image
    /// instead flips fore and aft along with left and right, and the wing ends up
    /// sweeping forwards into the direction of travel.
    let mirrored: Bool
    /// Half the gap between the shoulder sockets. The rig solves a wing with its shoulder
    /// at the origin, so without this both wings grow from the same point.
    let shoulderOffset: Double
    /// A fixed dihedral the shoulders hold on top of the beat, mirrored per side so the
    /// pair sits in a V.
    let dihedralBias: Double
    let far: Bool

    /// Body-space direction toward the eye, from the projection's null direction. Used to
    /// tell which face of a surface is showing.
    private let toCamera: SIMD3<Double>

    private let upperSkin: NSColor
    private let underSkin: NSColor
    private let ink: NSColor

    /// Body-space key light, up and over the viewer's shoulder.
    private static let keyLight = simd_normalize(SIMD3<Double>(-0.30, 0.30, 0.90))
    /// A weaker fill from below and in front. Without it the shading runs straight from
    /// lit to black and the wing reads as a faceted plate: what makes a form look round is
    /// that its darkest band sits *between* the key and the light bouncing back into the
    /// shadow side, not at the far edge.
    private static let fillLight = simd_normalize(SIMD3<Double>(0.55, -0.30, -0.40))

    /// How much broader the painted vane is than the rig's quad.
    ///
    /// `Feather.side` is a *shaft* half-width: the rig uses it to carry the axial twist,
    /// so a feather turned edge-on collapses toward its own shaft. It is not the width the
    /// feather should be drawn at. At the manifest's plumage it makes a 1:8 blade, and the
    /// design sheet's primaries are nearer 1:3 — the difference between a wing and a
    /// shuttlecock. Scaling it here keeps the collapse behaviour and fixes only the
    /// proportion; widening the rig's `halfWidth` instead would move where the fan's tips
    /// land and change the silhouette the beat was tuned against.
    private static let featherBreadth: Double = 2.1

    /// Fattens a projected outline that has collapsed toward a line, scaling it about its
    /// own centroid until it is at least `minAspect` as wide as it is long.
    ///
    /// Applied to *every* mass, not just the vanes. The rig's wing is a flat surface in
    /// three dimensions, so any part of it can turn edge-on and project to a sliver — and
    /// the parts that do are not always the feathers. At the top of the upstroke the wrist
    /// is folded far enough that the hand can be edge-on while the forearm is square on, so
    /// the primaries collapse; the spar tapers to nothing at the wingtip and goes first;
    /// the coverts have no width of their own to spare. Flooring only the feathers left the
    /// other two shooting spikes out past the wing.
    ///
    /// Scaling the outline it already has, rather than substituting a synthetic width,
    /// keeps each shape's own orientation and curvature, so the correction reads as the
    /// mass being seen at a shallower angle rather than as a different mass.
    ///
    /// Also reports the aspect the mass ends up at, so the outline can be thinned to suit:
    /// a full-weight line round a sliver is all line, and for the frame or two a wing
    /// spends crossing the line of sight it would otherwise go dark against the sky.
    private static func floorBreadth(_ points: [CGPoint],
                                     _ minAspect: CGFloat) -> (points: [CGPoint], aspect: CGFloat) {
        guard points.count > 2 else { return (points, 1) }
        var cx: CGFloat = 0, cy: CGFloat = 0
        for p in points { cx += p.x; cy += p.y }
        cx /= CGFloat(points.count)
        cy /= CGFloat(points.count)

        // Long axis taken as the direction of the furthest point from the centroid. Crude
        // for a fat shape and exact enough for a near-degenerate one, which is the only
        // kind this touches.
        var ax: CGFloat = 0, ay: CGFloat = 0, best: CGFloat = 0
        for p in points {
            let dx: CGFloat = p.x - cx, dy: CGFloat = p.y - cy
            let d: CGFloat = dx * dx + dy * dy
            if d > best { best = d; ax = dx; ay = dy }
        }
        let length: CGFloat = (ax * ax + ay * ay).squareRoot()
        guard length > 1e-6 else { return (points, 1) }
        ax /= length
        ay /= length
        let px: CGFloat = -ay, py: CGFloat = ax

        var alongMin = CGFloat.greatestFiniteMagnitude, alongMax = -alongMin
        var perpMin = CGFloat.greatestFiniteMagnitude, perpMax = -perpMin
        for p in points {
            let dx: CGFloat = p.x - cx, dy: CGFloat = p.y - cy
            let a: CGFloat = dx * ax + dy * ay
            let b: CGFloat = dx * px + dy * py
            alongMin = min(alongMin, a); alongMax = max(alongMax, a)
            perpMin = min(perpMin, b); perpMax = max(perpMax, b)
        }
        let span: CGFloat = alongMax - alongMin
        let want: CGFloat = span * minAspect
        let have: CGFloat = perpMax - perpMin
        guard have < want, want > 0 else { return (points, span > 0 ? have / span : 1) }
        // Capped, because a mass exactly edge-on has `have` at zero and the gain would run
        // away. Kept low: an over-inflated fan merges into one slab, which reads no better
        // than the spike it replaced.
        let gain: CGFloat = min(6, want / max(have, want / 6))

        let fattened: [CGPoint] = points.map { p in
            let dx: CGFloat = p.x - cx, dy: CGFloat = p.y - cy
            let a: CGFloat = dx * ax + dy * ay
            let b: CGFloat = (dx * px + dy * py) * gain
            return CGPoint(x: cx + ax * a + px * b, y: cy + ay * a + py * b)
        }
        return (fattened, have * gain / span)
    }

    init(chain: WingChain, view: WingView, mirrored: Bool,
         shoulderOffset: Double, dihedralBias: Double, far: Bool) {
        self.chain = chain
        self.view = view
        self.mirrored = mirrored
        self.shoulderOffset = shoulderOffset
        self.dihedralBias = dihedralBias
        self.far = far

        // Solve the direction that projects to nothing; that is the line of sight.
        let intoScreen = SIMD3<Double>(sin(view.yaw), cos(view.yaw), -tan(view.pitch))
        toCamera = -simd_normalize(intoScreen)

        ink = NSColor(srgbRed: 0.17, green: 0.19, blue: 0.22, alpha: 1)
        // "Top bright white, bottom warm gray", per the design sheet. The far wing is
        // across the body and takes the sky's light less directly, so both faces step down
        // here rather than being tinted at the node — a node tint greys the outline too,
        // and the far wing would lose its edges before it lost its light.
        upperSkin = far ? NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1)
                        : NSColor(srgbRed: 0.99, green: 0.99, blue: 1.00, alpha: 1)
        underSkin = far ? NSColor(srgbRed: 0.70, green: 0.69, blue: 0.66, alpha: 1)
                        : NSColor(srgbRed: 0.82, green: 0.80, blue: 0.77, alpha: 1)
    }

    // MARK: - Placing

    /// Reflect across the body's long axis if this is the far wing, then apply the held
    /// dihedral. Positions only — normals reflect differently, see `orientNormal`.
    private func orient(_ p: SIMD3<Double>, _ hold: simd_double3x3) -> SIMD3<Double> {
        hold * (mirrored ? SIMD3(-p.x, p.y, p.z) : p)
    }

    /// The V the shoulders hold on top of the beat, mirrored per side.
    ///
    /// This used to *search*: whenever the wing's plane came within 24 degrees of the
    /// line of sight it rolled the whole wing to the nearest angle that cleared it. From
    /// the toaster's camera the near wing points almost straight at the eye for the
    /// middle of its stroke, so that band covered nearly the whole beat — the wing sat
    /// pinned at one edge of it, jumped to the other, and sat there. It was the single
    /// largest reason the flap read as two poses rather than a motion.
    ///
    /// The edge-on moment is now handled where a bird handles it, in the rig: the hand
    /// trails the arm (`WingBeat.wristLag`) and the wing twists along its length, so the
    /// arm and the hand never cross the line of sight together. `floorBreadth` still
    /// catches any single mass that projects to a sliver. Nothing here may depend on
    /// the pose, or the stroke stops being continuous.
    private func hold(for solution: WingChain.Solution) -> simd_double3x3 {
        WingChain.rotation(about: SIMD3(0, 1, 0), (mirrored ? 1 : -1) * dihedralBias)
    }

    /// The normal reflects exactly as a position does — `(-x, y, z)`.
    ///
    /// The tempting alternative is the orientation-preserving normal transform,
    /// `det(M)·(M⁻¹)ᵀ = diag(1, -1, -1)`, but that answers a different question. It keeps a
    /// surface's *parametric* facing consistent after a handedness flip; here the question
    /// is which physical face points at the eye, and mirroring a right wing into a left one
    /// leaves its upper surface upper. The orientation-preserving form sends `+z` to `-z`,
    /// so the wing shows its underside for the whole beat.
    private func orientNormal(_ n: SIMD3<Double>, _ hold: simd_double3x3) -> SIMD3<Double> {
        hold * (mirrored ? SIMD3(-n.x, n.y, n.z) : n)
    }

    /// Orient into the body's frame, push out to this wing's shoulder socket, project.
    private func place(_ p: SIMD3<Double>, _ hold: simd_double3x3) -> CGPoint {
        view.project(orient(p, hold)
                     + SIMD3(mirrored ? -shoulderOffset : shoulderOffset, 0, 0))
    }

    // MARK: - Parts

    /// One drawable mass, already projected.
    private struct Part {
        var outline: [CGPoint]
        /// Un-oriented body-space normal, kept in three dimensions because the shading
        /// asks which way the surface faces, not where it landed.
        var normal: SIMD3<Double>
        /// Where a groove is scored across the mass, if it takes one.
        var shaft: (CGPoint, CGPoint)?
        /// Fraction of the ink weight this part's outline carries. Feathers inside the
        /// mass want a lighter line than the silhouette, or the wing reads as a net.
        var inkScale: Double = 1

        /// Narrowest this mass is allowed to project, as a fraction of its own length.
        /// Set near each part's natural aspect, so the floor only ever undoes a collapse
        /// and never reshapes a mass that is being seen honestly.
        var minAspect: CGFloat = 0.15

        init(outline: [CGPoint], normal: SIMD3<Double>, shaft: (CGPoint, CGPoint)? = nil,
             inkScale: Double = 1, minAspect: CGFloat = 0.15) {
            let floored = WingSkin.floorBreadth(outline, minAspect)
            self.outline = floored.points
            self.normal = normal
            self.shaft = shaft
            // Full weight once the mass is about twice its floor; down to half at it.
            let openness = Double(floored.aspect / max(0.01, minAspect * 2))
            self.inkScale = inkScale * max(0.5, min(1, openness))
            self.minAspect = minAspect
        }
    }

    /// A feather as a closed lobe: pinched at the quill, widest around two thirds out,
    /// rounded over at the tip.
    ///
    /// The shaft is projected honestly; the vane's half-width is projected and then
    /// floored, easing toward `minVaneAspect · length` as the true width vanishes. `root`
    /// is the projected shoulder, and only supplies a stable sign for the floor direction —
    /// a vane bulges away from the wing root, and once the true side vector has collapsed
    /// there is nothing left in it to take a sign from.
    private func lobe(_ f: WingChain.Feather, root: CGPoint,
                      _ hold: simd_double3x3) -> [CGPoint] {
        let mid = place(f.mid, hold)
        let base = place(f.base, hold)
        let tip = place(f.tip, hold)

        // Everything below is deliberately annotated CGFloat. Left to infer, the mix of
        // Double from the rig and CGFloat from CGPoint defeats the type checker outright.
        _ = root
        let projected: CGPoint = place(f.mid + f.side * WingSkin.featherBreadth, hold)
        let sideX: CGFloat = projected.x - mid.x
        let sideY: CGFloat = projected.y - mid.y
        let shaftX: CGFloat = tip.x - base.x
        let shaftY: CGFloat = tip.y - base.y

        func at(_ p: CGPoint, _ s: CGFloat, _ a: CGFloat) -> CGPoint {
            CGPoint(x: p.x + sideX * s + shaftX * a, y: p.y + sideY * s + shaftY * a)
        }

        // Asymmetric on purpose: a primary is scimitar-shaped, with the fuller curve on the
        // trailing side. A symmetrical lozenge reads as a petal. The tip takes three points
        // rather than one so it rounds over instead of coming to a spike — the sheet's
        // feathers are blunt, and a pointed tip is most of what makes a fan read as quills
        // rather than as plumage.
        return [
            at(base, -0.12, 0),
            at(base, 0.34, 0.03),
            at(mid, 0.94, 0),
            at(tip, 0.62, -0.17),
            at(tip, 0.34, -0.04),
            at(tip, 0, 0.02),
            at(tip, -0.30, -0.05),
            at(mid, -0.88, 0),
            at(base, -0.44, 0.08),
        ]
    }

    /// Coverts: two ranks of short rounded scales lying over the feather roots along the
    /// leading edge. They are what turns a fan of quills into a wing with a body — the
    /// design sheet calls them out as their own layer, and without them the arm sits on top
    /// of bare feather bases.
    ///
    /// Generated off the same bones the feathers hang from, so the ranks fan and fold with
    /// the wing instead of needing a timing of their own.
    private func coverts(for pose: WingBeat.Pose, from solution: WingChain.Solution,
                         _ hold: simd_double3x3) -> [Part] {
        let fold = 1 - Double(pose.spread)
        var parts: [Part] = []

        // Broad and few. Narrow scales in a row read as a ribcage; the rank is meant to
        // merge into one mass with a scalloped edge, so each scale has to be wide enough to
        // overlap its neighbours well before its own outline closes.
        let ranks: [(count: Int, lengthScale: Double, widthScale: Double, lift: Double)] = [
            (5, 0.52, 0.52, 0.00),
            (4, 0.31, 0.46, 0.20),
        ]

        for rank in ranks {
            for i in 0..<rank.count {
                let t = rank.count == 1 ? 0 : Double(i) / Double(rank.count - 1)
                // Span the elbow through to a third of the way along the hand, so the rank
                // crosses the wrist rather than stopping short of it and leaving a gap
                // where the wing bends most.
                let s = t * 1.34
                let bone: (SIMD3<Double>, SIMD3<Double>, simd_double3x3)
                if s <= 1 {
                    bone = (solution.joints[1], solution.joints[2], solution.forearmFrame)
                } else {
                    bone = (solution.joints[2], solution.joints[3], solution.handFrame)
                }
                let local = s <= 1 ? s : (s - 1) / 0.34
                let root = bone.0 + (bone.1 - bone.0) * local

                let angle = 0.16 + 0.30 * t + fold * 0.22 * (0.35 + t)
                // The coverts are the front of the aerofoil, where the upper surface is
                // still climbing toward its crest, so they rise off the bone's plane as
                // they run aft; the flight feathers behind them fall away again
                // (`Plumage.innerCamber`). Together that is the wing's section, and it
                // is why the wing seen edge-on is an arc rather than a line. Both halves
                // flatten with the fold.
                let rise = 0.24 * Double(pose.spread)
                let aft = simd_normalize(bone.2 * SIMD3(sin(angle), -cos(angle), rise))
                let across = bone.2 * SIMD3(cos(angle), sin(angle), 0)
                let normal = bone.2 * SIMD3(0, 0, 1)

                let length: Double = chain.secondaryPlumage.innerLength * rank.lengthScale
                let width: Double = length * rank.widthScale
                let lifted: SIMD3<Double> = normal * (chain.upperArm * 0.02)
                    + aft * (length * rank.lift)
                let base: SIMD3<Double> = root + lifted
                let tip: SIMD3<Double> = base + aft * length
                let belly: SIMD3<Double> = base + aft * (length * 0.55)

                // Written as explicit steps rather than one array of sums: an array literal
                // of eight SIMD expressions is enough to defeat the type checker.
                var outline: [SIMD3<Double>] = []
                outline.append(base - across * (width * 0.30))
                outline.append(base + across * (width * 0.34))
                outline.append(belly + across * width)
                outline.append(tip + across * (width * 0.42))
                outline.append(tip)
                outline.append(tip - across * (width * 0.42))
                outline.append(belly - across * width)
                outline.append(base - across * (width * 0.62))

                parts.append(Part(outline: outline.map { place($0, hold) }, normal: normal,
                                  shaft: nil, inkScale: 0.62, minAspect: 0.30))
            }
        }
        return parts
    }

    /// The arm drawn as a tapered spar — thick at the shoulder, thin at the wrist.
    ///
    /// "Thick leading edge, thin trailing edge" is one of the sheet's four rendering notes,
    /// and a stroked polyline cannot express it: a stroke has one width and no lit side, so
    /// it stays a line however heavy it is. A filled taper has a silhouette that narrows,
    /// which is what reads as a limb running out to a wrist.
    private func spar(from solution: WingChain.Solution, _ hold: simd_double3x3) -> Part {
        let joints = solution.joints
        let frames = [solution.forearmFrame, solution.forearmFrame, solution.handFrame]
        let widths = [chain.upperArm * 0.34, chain.upperArm * 0.25,
                      chain.upperArm * 0.15, chain.upperArm * 0.085]

        var front: [SIMD3<Double>] = []
        var back: [SIMD3<Double>] = []
        for (i, joint) in joints.enumerated() {
            let frame = frames[min(i, frames.count - 1)]
            // Across the bone and inside the wing plane, so the spar keeps its section as
            // the arm folds rather than flattening at the elbow.
            let across = frame * SIMD3(0, 1, 0)
            front.append(joint + across * widths[i] * 0.42)
            back.append(joint - across * widths[i])
        }
        // The spar is a limb and is legitimately slender, so its floor sits well under the
        // others — but not at zero: it tapers to nothing at the wingtip, so it is the first
        // thing to turn into a spike.
        return Part(outline: (front + back.reversed()).map { place($0, hold) },
                    normal: solution.forearmFrame * SIMD3(0, 0, 1),
                    shaft: nil, inkScale: 0.9, minAspect: 0.13)
    }

    /// A rounded mass over the shoulder, deliberately heavier than the feathers converging
    /// on it so it anchors the wing instead of looking like a bundle of quills tied
    /// together.
    private func shoulder(from solution: WingChain.Solution,
                          _ hold: simd_double3x3) -> Part {
        // Small and pushed well down the upper arm. At the mass the sheet's shoulder has it
        // sat proud of everything else as a detached egg — the joint wants to be *under*
        // the spar, reading as the root the arm grows out of, not a bead threaded onto it.
        let radius = chain.upperArm * 0.42
        let towardElbow = simd_normalize(solution.joints[1] - solution.joints[0])
        let centre = solution.joints[0] + towardElbow * (radius * 0.88)
        let ring = (0..<14).map { i -> SIMD3<Double> in
            let a = Double(i) / 14 * 2 * .pi
            return centre + solution.forearmFrame * SIMD3(cos(a) * radius,
                                                          sin(a) * radius * 0.78, 0)
        }
        return Part(outline: ring.map { place($0, hold) },
                    normal: solution.forearmFrame * SIMD3(0, 0, 1),
                    shaft: nil, minAspect: 0.62)
    }

    /// Everything to be drawn, already in paint order.
    ///
    /// Feather order within a rank is decided by which end of the span is further from the
    /// eye, not by sorting the feathers against each other. They are very nearly coplanar,
    /// so their depths sit within rounding of one another and a true sort shuffles them
    /// from frame to frame — which, once the frames are baked, becomes a visible crawl. One
    /// boolean per pose flips at most twice a cycle, and it flips while the wing is edge-on.
    private func parts(for pose: WingBeat.Pose) -> (parts: [Part], hold: simd_double3x3) {
        let solution = chain.solve(for: pose)
        let held = hold(for: solution)
        let primaries = chain.primaries(for: pose, from: solution)
        let secondaries = chain.secondaries(for: pose, from: solution)
        let root = place(solution.joints[0], held)

        func rigDepth(_ p: SIMD3<Double>) -> Double {
            view.depth(orient(p, held)
                       + SIMD3(mirrored ? -shoulderOffset : shoulderOffset, 0, 0))
        }
        let outboardIsFurther = rigDepth(solution.joints[3]) > rigDepth(solution.joints[0])

        func rank(_ feathers: [WingChain.Feather], frame: simd_double3x3) -> [Part] {
            let ordered = outboardIsFurther ? feathers : feathers.reversed().map { $0 }
            return ordered.map { f in
                let axis = f.tip - f.base
                var normal = simd_cross(axis, f.side)
                let mag = simd_length(normal)
                normal = mag > 1e-9 ? normal / mag : frame * SIMD3(0, 0, 1)
                if simd_dot(normal, frame * SIMD3(0, 0, 1)) < 0 { normal = -normal }
                let quill = place(f.base + axis * 0.10, held)
                let end = place(f.base + axis * 0.86, held)
                return Part(outline: lobe(f, root: root, held), normal: normal,
                            shaft: (quill, end), inkScale: 0.72, minAspect: 0.15)
            }
        }

        let plumage = rank(secondaries, frame: solution.forearmFrame)
            + rank(primaries, frame: solution.handFrame)
        // Shoulder before the spar, so the spar's thick end runs over it and the two read
        // as one limb. The other way round the joint sits on top as a separate bead.
        let arm = coverts(for: pose, from: solution, held)
            + [shoulder(from: solution, held), spar(from: solution, held)]

        // The arm carries the plumage on the wing's *upper* face. Once the wing has rolled
        // far enough to show its underside, the feathers are between the eye and the arm,
        // and drawing the arm over them anyway is what reads as the wing being transparent.
        let handNormal = simd_normalize(solution.handFrame * SIMD3<Double>(0, 0, 1))
        let showingUnder = simd_dot(orientNormal(handNormal, held), toCamera) < 0
        return (showingUnder ? arm + plumage : plumage + arm, held)
    }

    // MARK: - Bounds

    /// Union of every pose's ink, in projected rig units with the shoulder socket at the
    /// origin.
    ///
    /// Every baked frame shares this one rect. Fitting each frame to its own extent would
    /// pack tighter and is wrong: the sprite is positioned by its centre, so a per-frame
    /// rect slides the whole wing around the shoulder as the beat runs.
    func bounds(over poses: [WingBeat.Pose]) -> CGRect {
        var minX = CGFloat.greatestFiniteMagnitude, minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        for pose in poses {
            for part in parts(for: pose).parts {
                for q in part.outline {
                    minX = min(minX, q.x); maxX = max(maxX, q.x)
                    minY = min(minY, q.y); maxY = max(maxY, q.y)
                }
            }
        }
        guard maxX > minX, maxY > minY else { return .zero }
        // Catmull-Rom bulges past its control points, and the outline, the drop shadow and
        // its blur all paint outside them as well.
        let pad = CGFloat(chain.upperArm * 0.40)
        return CGRect(x: minX - pad, y: minY - pad,
                      width: (maxX - minX) + 2 * pad, height: (maxY - minY) + 2 * pad)
    }

    // MARK: - Drawing

    /// Paint one pose. The context must already have projected rig unit `(0, 0)` at the
    /// shoulder socket, y up.
    func draw(_ pose: WingBeat.Pose, into ctx: CGContext) {
        let inkWidth = chain.upperArm * 0.062
        let (drawn, held) = parts(for: pose)

        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        for part in drawn {
            let path = WingSkin.smoothClosed(part.outline)
            guard !path.isEmpty else { continue }
            let (tone, under) = shade(part.normal, held)

            // Solid pass first, purely to lay the drop shadow down. A shadow set on the
            // gradient pass instead is the shadow of the *clipped* gradient, which CG
            // renders far more slowly and which softens differently as the tone changes.
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -chain.upperArm * 0.038),
                          blur: chain.upperArm * 0.075,
                          color: NSColor(white: 0, alpha: far ? 0.14 : 0.20).cgColor)
            ctx.setFillColor(NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1).cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.restoreGState()

            let base = blend(upperSkin, underSkin, CGFloat(under))
            let body = blend(base, ink, CGFloat((1 - tone) * 0.34))
            let box = path.boundingBoxOfPath
            fillLinearGradient(ctx, path: path,
                               colors: [lighten(body, 0.26), body, warm(body, 0.13)],
                               locations: [0, 0.42, 1],
                               start: CGPoint(x: box.midX, y: box.maxY),
                               end: CGPoint(x: box.midX, y: box.minY))

            ctx.addPath(path)
            ctx.setStrokeColor(ink.withAlphaComponent(far ? 0.82 : 1).cgColor)
            ctx.setLineWidth(CGFloat(inkWidth * part.inkScale))
            ctx.strokePath()
        }

        // Grooves last, over the masses they score. Suggesting feather structure this way
        // rather than drawing each vane keeps the sheet's "broad shapes, few feather
        // details" while still giving the eye something to read the fold against.
        ctx.setStrokeColor(ink.withAlphaComponent(0.20).cgColor)
        ctx.setLineWidth(CGFloat(inkWidth * 0.55))
        for part in drawn {
            guard let shaft = part.shaft else { continue }
            ctx.move(to: shaft.0)
            ctx.addLine(to: shaft.1)
        }
        ctx.strokePath()
    }

    /// How lit a surface is and how far it has rolled its underside toward the eye.
    private func shade(_ normal: SIMD3<Double>,
                       _ hold: simd_double3x3) -> (tone: Double, under: Double) {
        guard simd_length(normal) > 1e-9 else { return (0.85, 0) }
        let oriented = orientNormal(simd_normalize(normal), hold)
        let facing = simd_dot(oriented, toCamera)
        let under = max(0, min(1, (0.25 - facing) / 0.7))

        var lightward = oriented
        if simd_dot(lightward, toCamera) < 0 { lightward = -lightward }
        let key = max(0, simd_dot(lightward, WingSkin.keyLight))
        let fill = max(0, simd_dot(lightward, WingSkin.fillLight))
        // A high floor on purpose. The sheet's material note is "soft, slightly matte" on a
        // white wing, and white in shadow is still light — the shading has perhaps a
        // quarter of a stop to work in. Letting the term run down toward zero, which is
        // what a physical lambert would do, turns every feather that is not square to the
        // key into wet cement.
        return (min(1, 0.74 + 0.20 * key + 0.12 * fill), under)
    }

    // MARK: - Colour

    /// Both operands are forced into sRGB first. `NSColor.white` and friends are in the
    /// generic grey space, and asking one of those for `redComponent` raises rather than
    /// converting.
    private func blend(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        let k = max(0, min(1, t))
        let x = a.usingColorSpace(.sRGB) ?? a
        let y = b.usingColorSpace(.sRGB) ?? b
        return NSColor(srgbRed: x.redComponent + (y.redComponent - x.redComponent) * k,
                       green: x.greenComponent + (y.greenComponent - x.greenComponent) * k,
                       blue: x.blueComponent + (y.blueComponent - x.blueComponent) * k,
                       alpha: 1)
    }

    private func lighten(_ c: NSColor, _ t: CGFloat) -> NSColor {
        blend(c, NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), t)
    }

    /// Down in value and *toward* orange as it goes, so the shadowed edge of a white
    /// feather stays warm grey rather than turning blue-grey. The sheet is explicit about
    /// this; a neutral darken is what makes cartoon white read as plastic.
    private func warm(_ c: NSColor, _ t: CGFloat) -> NSColor {
        let k = max(0, min(1, t))
        let x = c.usingColorSpace(.sRGB) ?? c
        return NSColor(srgbRed: x.redComponent * (1 - 0.12 * k),
                       green: x.greenComponent * (1 - 0.145 * k),
                       blue: x.blueComponent * (1 - 0.19 * k),
                       alpha: 1)
    }

    // MARK: - Shaping

    /// A closed path through `points`, rounded by Catmull-Rom. Straight segments read as
    /// folded paper; these masses want to look inflated.
    static func smoothClosed(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard points.count > 2 else { return path }
        let n = points.count
        path.move(to: points[0])
        for i in 0..<n {
            let p0 = points[(i - 1 + n) % n]
            let p1 = points[i]
            let p2 = points[(i + 1) % n]
            let p3 = points[(i + 2) % n]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        path.closeSubpath()
        return path
    }
}
