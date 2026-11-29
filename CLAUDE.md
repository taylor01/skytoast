# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

`SkyToast` — a macOS screensaver (`.saver` bundle) of winged toasters and drifting
toast crossing a starfield. An original-art homage to Berkeley Systems' After Dark
"Flying Toasters": **do not** copy or reference their assets, code, or trademarked
names in the product name or bundle identifier.

`flying-toasters-spec.md` is the original requirements document and still governs
scope — in particular the "Explicitly out of scope" and "Definition of done"
sections. Where the spec and the built code now differ, the code is deliberate and
the differences are noted below.

Built for macOS 26, Apple Silicon, Swift 5 language mode. Dependencies are limited
to Foundation, AppKit, ScreenSaver and SpriteKit — no SPM, no Xcode project.

## Commands

```sh
./build.sh                        # compile, sign, install to ~/Library/Screen Savers/
./preview.sh                      # run the scene in a plain window
./preview.sh --snapshot out.png   # simulate ~3s, write a PNG, exit
./preview.sh --artsheet out.png   # the static line-up, to a PNG
./preview.sh --from top-left      # fly in from another corner
./preview.sh --span 2             # two windows onto one shared sky, like two displays
./preview.sh --tumble 1           # a toast somersault every second, instead of rarely
./preview.sh --span 2 --snapshot out.png   # ...captured side by side, seam marked
./wingsheet.sh out.png            # the wing artwork alone — no SpriteKit at all
./wingsheet.sh out.png --strip 24 # 24 consecutive frames of the beat, for judging motion
./wingframe.sh out.png            # the bare joint rig, as a wireframe
./verify.sh [cycles]              # exercise the installed .saver (default 20)
```

There is no unit test suite. `verify.sh` is the automated check: it loads the
installed bundle, confirms `NSPrincipalClass` resolves, confirms a zero-size init
frame recovers, and runs repeated preview instantiate/teardown cycles while
watching RSS.

**Use `./wingsheet.sh` for anything to do with the wings.** It renders `WingSkin`
straight to a PNG through Core Graphics — no view, no scene, no window server — in
about a second, at the eight cycle fractions the design sheet uses, so a render can
be laid beside the sheet and compared pose for pose. `--yaw` and `--dihedral`
override the manifest's mount without editing it, and `--zoom a,b,c,d` replaces the
eight sheet poses with four arbitrary ones for looking closely at whichever quarter
of the stroke is misbehaving. `--strip N` draws N evenly spaced frames of the whole
toaster in reading order (`--wings-only` drops the body): the eight sheet poses judge
artwork, the strip judges *motion*, because a jump or a stretch where nothing moves
shows as a break in the row. `preview.sh --artsheet` still exists for whole
toasters, but it is far slower and it goes through SpriteKit.

`build.sh` ends by killing `legacyScreenSaver` / `ScreenSaverEngine`. That is not
cleanup: macOS mmaps the `.saver` binary, so skipping it means testing the previous
build without realising it.

## Architecture

`SkyToastView` (`ScreenSaverView`) owns nothing but an `SKView` presenting a
`SkyToastScene`. SpriteKit drives its own frame updates, so `animateOneFrame()` is
intentionally empty — adding a timer alongside SpriteKit's loop would fight it.

**The flock is a model, not a set of nodes** (`Sources/Sky.swift`). macOS makes one
`SkyToastView` per display, all in one process, and SpriteKit cannot put a node in two
scenes. So `Sky` holds the flock as plain `Flyer` values in AppKit's global screen
space — points, y up, which is also how a scene is laid out — and each scene draws
whichever flyers fall inside its own view, offset by where that view sits on screen. A
toaster leaving one display arrives on the next because both scenes read the same
`Flyer`. The non-preview views share `Sky.shared()`, whose bounds are the box round
every display and are re-measured each second; a settings thumbnail, a capture and the
plain preview window each get a private sky the size of their scene.

That only works because **everything about a flyer is a pure function of the sky's
clock**: position, drift bob, toast pop, wing phase. Nothing inside `Toaster` or
`Toast` runs as an `SKAction` any more; `SkyToastScene.update` sets it all each frame.
Reintroduce an action or a `random` inside a node and two displays will disagree about
the half of a toaster each is showing. It also means a scene only builds nodes for
flyers near its view and can build one late with no visible join.

The direction of flight is the one user setting (`Settings.swift`): which corner the
flock comes from, chosen in the Options sheet and stored in `ScreenSaverDefaults`. The
sheet is built in code because there is no nib and nothing to compile one. Saving
calls `Sky.apply(direction:)`, which restarts every live sky, thumbnail included.

**The toaster body is an image asset. The wings, the toast and the stars are drawn
in code.** The procedural ones are drawn once into a `CGContext`
(`Sources/Texture.swift`), converted to an `SKTexture` and cached in a `static let`
shared by every instance; those textures rasterise at 2x, so nodes must be built via
`ProceduralSprite.makeNode()` or they draw at double size.

A toaster is assembled from a manifest under `Assets/<design>/toaster.json`
(`ToasterDesign`), which names a body image and either wing *images* or a
`procedural` block describing a joint rig. Designs are discovered at runtime, so a
new body is a folder drop rather than a code change. `build.sh` copies `Assets/` into
`Contents/Resources`; `ToasterDesign.assetRoot()` finds it there when installed and
in the working tree when running under the preview harness.

`ToasterDesign.resolveWing` is the **only** place a `procedural` block is
interpreted. Both the screensaver and the sheet tools go through it, because two
copies of that mapping is how a sheet ends up showing a wing the screensaver never
draws — and the sheet is the only way the artwork gets looked at, so the drift is
silent in exactly the direction that matters.

Things that will bite:

- **The artwork already faces its direction of travel** — lever end leading, wings
  trailing. So leftward flight passes `facing: 1` and does *not* mirror; only
  rightward flight does. Getting this wrong looks subtly off rather than obviously
  broken.
- Manifest coordinates are **top-left origin**; SpriteKit's are bottom-left, so every
  y is flipped on the way in.
- `directory` on `ToasterDesign` is filled in after decoding and must stay out of
  `CodingKeys`, or the decoder demands it from the JSON.
- The shadow layer is supported but omitted: these fly against a starfield, with no
  surface to cast onto.

The older image-wing path (`WingRig`, `wing-near.png` / `wing-far.png`, hinge and
attachment points) is still in the code and still works, but no live design uses it —
every enabled design is `procedural`. If you go back to it: each wing rotates about
its hinge rather than its centre, the hinge becoming the sprite's `anchorPoint` and
the attachment point its `position`; both wings share one shoulder and fan from it
rather than splaying to opposite ends of the body; and `wing-far.png` is an exact
mirror of `wing-near.png`, so the far wing uses the *near* asset with a phase lag and
an `angleOffsetDeg`, since a phase offset alone barely separates them at the ends of
the stroke where the angle track is slowest.

## The wings

Three files, in a deliberate order, and nothing later feeds back into anything
earlier:

    WingSkeleton.swift   the beat and the joint chain — where the wing *is*
    WingSkin.swift       Core Graphics artwork over that rig — how it is *painted*
    ProceduralWing.swift bakes the skin to a texture atlas, plays it as a sprite

**The beat is a travelling wave, and every term in it is a smooth periodic function of
one phase.** `WingBeat` has no keyframes, no piecewise curves and no per-frame state.
What it models, in order of how much each buys:

- **Root-to-tip lag** (`elbowLag`, `wristLag`). The forearm and hand follow the
  shoulder's stroke late, so the wing bows up under load on the downstroke and the hand
  trails below the arm on the recovery. This is what makes it fluid, and it is also the
  edge-on defence — see below.
- **A Z-fold on the upstroke**: humerus back, forearm forward, hand back, coupled off
  one `spread`, reaching `foldDepth` (0.6) rather than closing. The feather fan
  *closes* across the wrist as it folds. Bending every joint aft, as this once did,
  curls the wing into a hook; flaring the fan on the fold is backwards.
- **Feathers overlap like louvres and the wing is cambered** (`Plumage.stagger`,
  `innerCamber`/`outerCamber`, and the coverts' rise in `WingSkin`). Every vane holds a
  standing roll about its shaft, the coverts climb aft and the flight feathers fall away
  behind them. A wing whose feathers all lie in the bone's plane collapses to a line in
  one instant; this one shows an arc of staggered vanes instead.
- **Twist along the span**: slight pronation under load, strong supination of the hand
  on the recovery (`handSupination`).
- **A tilted stroke plane**: forward at the bottom, aft at the top, sweep slightly out
  of step so the tip draws a loop.
- **A longer downstroke**, through a smooth phase warp. Two straight segments joined at
  the reversals is continuous in phase but not in rate, and kicks twice a beat.

**The edge-on problem is geometric and is solved by the stroke, not by a guard.** The
camera looks almost along the span, so the near wing's plane crosses the line of sight
at about 32° of elevation. `WingSkin.hold` used to roll the wing out of a 24° band
either side of that — which covered nearly the whole stroke, so the wing sat pinned at
one edge of the band, snapped to the other and sat there. That snap, not the frame
rate, was why the flap read as choppy. `hold` is now a constant. Instead the manifest
centres the stroke on the crossing so the wing passes it at full speed, and the lag
means the arm and hand never cross together. Above the crossing the eye sees the warm
underside, below it the white upper face. Do not reintroduce a pose-dependent
correction in the skin, and do not shift the stroke to one side of the crossing: it
then lingers edge-on at a reversal.

`./wingframe.sh` prints checks on the rig; they were rewritten for this model.

`WingSkin` draws into a `CGContext` and knows nothing about SpriteKit. That split is
load-bearing twice over: it is what lets `wingsheet.sh` render the artwork with no
view at all, and it is what makes gradients, a drop shadow and per-feather shading
affordable, because they are paid once at bake rather than every frame.

- **Discrete masses, not one smoothed silhouette.** Every feather and covert is its
  own closed lobe with its own outline. The previous skin ran a Catmull-Rom spline
  through the feather tips, which rounds away the scalloped edge the primaries cut —
  and that edge is most of what identifies the shape as a wing at sprite size. The
  spline is now used only to round each lobe.
- **`WingSkin.floorBreadth` fattens any single mass that projects to a sliver**, and
  thins its outline to match — a full-weight line round a sliver is all ink and goes
  dark against the sky. It is a per-mass patch for the frame or two of crossing, not a
  substitute for the stroke geometry above.
- **`featherBreadth` exists because `Feather.side` is a shaft half-width, not a
  drawing width.** The rig uses it to carry the axial twist. Drawn at face value it
  makes a 1:8 blade; the sheet's primaries are nearer 1:3.
- The shading floor is high on purpose (`0.74 + …`). White in shadow is still light,
  and a physical lambert running down toward zero turns every feather that is not
  square to the key into wet cement.

`WingAtlas` bakes one frame per display refresh into a packed texture at first use,
keyed on the rig's own numbers and shared by every toaster — System Settings builds
and discards views constantly, so a per-instance bake would be re-paid on every one.
At the manifest's 400 ms cycle that is 24 frames. `verify.sh` settles at about 122 MB RSS
(it was 81 MB with the 13-frame, unblurred atlas).

Five things in there are load-bearing, and the first was got wrong twice:

- **Frame count is not a smoothness dial.** What makes a baked flap look choppy is the
  *ratio* of the frame interval to the refresh interval, not the frame count. 48
  frames over a 620 ms cycle puts them 12.9 ms apart against a 16.7 ms refresh — a
  ratio of 1.29, so each refresh advances the pose by one step or by two, irregularly,
  and the wing appears to speed up and slow down twofold frame to frame. Going 24 → 48
  barely helped because it did not change that. `frameCount(for:)` instead derives the
  count as `period × 60`, landing exactly one frame per refresh, which is even and so
  reads as smooth. It holds at 120 Hz too — each frame simply shows for two refreshes.
- **Frames are picked by rounding, from a clock that never restarts and sits on the
  scene's own refresh grid.** `ProceduralWing.update` takes the *nearest* frame, with a
  phase offset snapped to a whole frame. Truncating put every aligned toaster on a
  knife edge (6.999 → frame 6 again), and a per-beat repeating action dropped its
  overshoot at each wrap. The wing clock is deliberately *not* the flyer's age: a flyer
  is born on some other display's frame time, so its age lands between frames here.
  `SkyToastScene.update` runs the beat on its own frame clock, started from the age
  rounded to a whole sixtieth — at most half a frame out from the neighbouring display,
  which no one can see, where an unaligned clock flickers, which everyone can.
- **Each frame is a half-frame exposure, not an instant** (`WingAtlas.shutter`). The
  bake averages up to sixteen sub-poses per frame, chosen from how far the wing travels
  while the shutter is open, so the fast crossing frames come out as a swept fan rather
  than a blade and the slow frames at the reversals stay sharp. The average is done by
  hand in 32-bit sums; layering 8-bit draws at 1/N alpha loses white. `wingsheet.sh`
  cannot show this, since it never touches the atlas — set `SKYTOAST_DUMP_ATLAS=<dir>`
  on any preview run to write the baked sheets out as PNGs and log the bake time.
- **Keep `cycleMs` a whole number of sixtieths of a second** — 20/60 = 333.3333,
  24/60 = 400, 27/60 = 450 — or the alignment is only approximate. A round-looking
  225 is 13.5 sixtieths and is the worst available value. And the procedural path deliberately runs with **no
  rate jitter**: stretching one toaster's cycle ±8% pulls its frame grid off the
  refresh grid and the judder comes straight back. A flock stays out of unison on the
  random phase offset alone.
- **Cells are sized to the largest single pose, not the whole beat's envelope.** The
  wing swings through a wide arc, so the union of every pose is about twice the area
  any one of them occupies, and a cell that size is mostly empty pixels paid for on
  every frame. Each frame is centred on its own pose and `ProceduralWing.update` moves
  the sprite to that frame's recorded centre.

`pixelsPerUnit` is derived from the deepest depth scale the scene uses, not guessed.
The art sheet draws toasters larger than the scene ever does and will be slightly
soft, which is the right trade because artwork is judged through `wingsheet.sh`,
which never touches the atlas.

**Haze is a tint on the wing sprite, never node alpha.** Alpha was correct while the
wing was a stack of shape nodes with no texture to tint. Now it reads as a bug: a
distant wing goes translucent and the stars, the chassis and the wing's own spar show
through the plumage.

**`yaw` is the quarter turn, `dihedralBias` is not a look.** Wing yaw is
`pi/2 + Isometric.yaw = 1.991`, not the body's 0.42, because a wing spans across the
toaster's *depth* while `Isometric` treats x as its length. Setting it to the body's
own yaw was tried: the span then runs fore-and-aft and the toasters read as slewing
sideways through the sky. `dihedralBias` (0.50) is half of where the stroke sits against the
camera's crossing angle; the other half is `dihedralMin/Max`. It was once 1.28 — a 73°
V — purely to dodge the edge-on collapse, which made the wings read as vertical
plumes. Do not push it back up.

**Delivered artwork needs three different repairs, and confusing them damages it.**
`Assets/refresh.sh <pack>` runs the right ones on the right files in the right order;
use it rather than invoking the tools by hand.

- `Tools/cleanassets.swift` removes an opaque **backing rectangle**. The wings have
  one; the body does not. Pointed at an already-clean cutout the flood walks straight
  through the artwork — it hollowed out the body's chrome oval and lid on the first
  attempt. Area alone cannot distinguish the cases (the wings legitimately shed 55% of
  their solid pixels), so the safeguard is the printed number plus the named pipeline,
  not a threshold. That number must be measured *before* the pixels are cleared, or it
  reads zero forever.
- `Tools/fillholes.swift` closes transparent regions **the image border cannot reach**.
  The body needed it: its lever, lever groove and slot interiors were near-black and
  got keyed out with the background, so stars and the far wing showed through the
  toaster in flight. Holes are found as transparent pixels the border cannot reach,
  then inpainted by growing inward from their edges so each takes its surroundings'
  colour rather than one flat fill.
- `Tools/closecracks.swift` closes thin transparent **seams between panels** — the
  outline of the chrome side plate where it meets the olive shell, and the join under
  the lid. `fillholes` cannot see these and must not be widened to: every seam runs out
  to the silhouette at one end or both, so the background flood reaches straight down
  it and it never counts as enclosed. It is also only looking below alpha 40, and a
  keyed antialiased line lands anywhere in the range.

Three things about `closecracks` are worth knowing before changing it:

- A crack is identified **geometrically**, not by connectivity: a pixel is interior if
  rays from it strike solid artwork on both sides in at least three of four axes. A
  seam is thin, so the axes crossing it bracket even when the axis running along it
  escapes; a pixel on the real silhouette brackets nothing, because the outward half of
  every axis leaves the shape. That asymmetry is what keeps the outline from being
  welded shut.
- It **sweeps repeatedly**. A seam's ends do not bracket on the first pass and survive
  as a dotted tail; once the middle is solid they are enclosed and the next sweep takes
  them. The body closes in two sweeps — 4687 pixels then 402, then zero.
- It fills from the **nearest** solid pixel, not the average of the neighbours the way
  `fillholes` does. Averaging is right for a hole, where the surroundings are one
  material. A seam has chrome on one side and olive on the other, and averaging across
  it blends them ring by ring into a stippled dotted line down the join that looks
  worse than the gap did.

**Judging this class of bug needs a loud background.** Composite the PNG over magenta
and look; against the near-black sky a one-pixel seam is invisible in a still and only
shows as a shimmer in motion.

**The toast is still procedural** and drawn on the shared axonometric basis
(`Isometric` in `Texture.swift`) — a square slab whose top face projects to a rhombus.
It must never be rotated as a sprite: all slabs hold the same orientation, and turning
one in screen space reads as a glitch. The somersault is the one exception and is not a
sprite rotation: every 14–40 s the `Sky` picks a single slice in plain view (never two
at once) and `ToastTumble` plays the slab turned end over end in 3D, redrawn on the
same projection for each of 30 steps of half a turn. The angle is a function of the
sky's clock like everything else, so two displays agree on it. Its top is pale at the rim and scorched in the middle; the
inverse (a light inset panel) looks like a biscuit.

`Tools/main.swift`'s art sheet freezes each toaster's actions and can step a design
through its wingbeat (`poseForArtSheet`), so successive sheets are comparable —
without that you are judging wing placement against a random frame. It also scales
with `*=` rather than `setScale`, which would overwrite the mirror and make every
toaster look identically oriented.

**Depth is the organising idea of the scene.** Every flyer draws one `Depth` value
in 0–1 and derives scale, speed, draw order and atmospheric haze from it. Draw order
is the flyer's *rank* by depth times a wide band, not the depth itself: a toaster is a
stack of layers whose z values add to its own, so a z read straight off the depth let
a slice of toast a shade nearer slip between a toaster's body and its near wing. Speed
tracking size is what makes the field read as 3D — near toasters overtake far ones.
Changing any of these independently of the others will flatten the effect.

**Everything travels one shared diagonal** (`FlightDirection`, ~19° off horizontal;
right-to-left and sinking by default, as the original did). `Sky.entryPoint` picks a
spawn on one of the two upstream edges, weighted by how much of the flow crosses each —
an unweighted pick starves the upstream corner — and `Sky.hasLeft` retires a flyer past
either downstream edge. Both derive their edges from the direction's two signs, and so
does the artwork mirroring, so all four corners work from the one value.

**Layered node structure** on both `Toaster` and `Toast`: an outer container the
scene places on the flight path, and inner nodes carrying the drift bob, the
wingbeat bob and the pitch (or, for toast, the ejection pop). The splits exist
because several of those write vertical position, and two writers on one node fight;
collapsing them will break the motion. `Toaster`'s doc comment maps the levels.

The sky owns toast spawning, including slices ejected mid-flight. The slot position is
computed from the `Flyer` rather than asked of a node, because no one scene's node *is*
the toaster.

## Deliberate departures from the spec

All of these came from comparing against video of the original, and were confirmed
with the user. Do not "fix" them back toward the spec text.

- Flight is diagonal and depth-driven, not level with independent random
  scale/speed.
- Flight runs **right-to-left** by default, not left-to-right as the spec says. The
  spec was wrong about the original on this point.
- There is a configure sheet, and the flock spans displays. The spec ruled out the
  sheet and gave each display an independent scene; the user asked for both.
- Toast flies the same diagonal as everything else rather than falling under
  gravity, and also spawns on its own, not only from toaster slots.
- `Sources/Texture.swift` and `Tools/` are not in the spec's file list. `Tools/` is
  development-only and never enters the bundle.
- Toasters are image assets, not procedural. The spec forbade a sprite pipeline only
  because no artwork existed; artwork now exists, and a manifest-driven pipeline is
  what makes new bodies and wings possible without code changes.
- The starfield stays, though the original had a plain black sky, because the spec
  asks for 150–250 stars explicitly.

## Artwork provenance

The toaster artwork under `Assets/` was generated for this project by the user and
is theirs to use. Earlier passes matched the original by eye; `github.com/
robertventurini/FlyingToasters` has extracted sprites useful for **reference only** —
that repo's README states the images are © 1989 Berkeley Systems Inc., and its MIT
licence covers only the author's code. Do not vendor those.

`./preview.sh --artsheet out.png` renders a static line-up at large scale. Use it,
not the moving field, when changing artwork — far easier to judge and much faster to
iterate against.

## Host-environment pitfalls

Already handled, and worth preserving:

- `init(frame:isPreview:)` can hand over a zero-size rect. `viewDidMoveToWindow`
  substitutes the main screen's size when `bounds.isEmpty`, then accepts whatever
  bounds it is given.
- System Settings builds and discards views constantly for the picker thumbnail, so
  `stopAnimation()` must fully release — `presentScene(nil)` plus niling refs.
- The scene prewarms with toasters already mid-flight, because a thumbnail may only
  live a second and an empty sky looks broken.
- When measuring for leaks, wrap each cycle in `autoreleasepool`. Without it the
  views pile up in the outer pool and flat memory use looks like a leak.
- **`SKView.texture(from:)` needs a live rendering view, and without one it hangs
  rather than failing.** Every capture used to go through it, so `--artsheet` and
  `--snapshot` did not work at all — two instances were found still running hours
  later. Captures now go through `SKRenderer` into a Metal texture, which needs no
  view and no window server, and `--snapshot` simulates its delay by stepping the
  renderer's clock rather than waiting, so it is deterministic as well as fast.
- **`SKRenderer` and `scaleMode = .resizeFill` do not mix.** `resizeFill` sizes the
  scene from its view, and there is no view; the scene collapses and renders nothing
  but its clear colour, while still reporting the right size and the right children
  throughout. `renderOffscreen` forces `.fill`. This one costs hours if you do not
  know it — it looks exactly like a texture-upload problem, and it is not.
- SpriteKit's clock is absolute. Feeding `SKRenderer.update(atTime:)` times that
  start at zero makes it treat every frame as long past, and it draws nothing.

## Out of scope

No sound, no settings beyond the flight direction, no Intel or
pre-Tahoe support, no notarised distribution, no networking or telemetry.
