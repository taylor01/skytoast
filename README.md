# SkyToast

A macOS screensaver: winged toasters and drifting toast crossing a starfield
right-to-left on a shallow downward diagonal, sized and paced by distance. An homage
to the After Dark classic.

![Winged toasters and slices of toast flying across a starfield](docs/screenshot.jpg)

Each toaster is a body image plus a pair of wings that are *generated*, not drawn: a
3D joint rig (shoulder, elbow, wrist, feathers) driven by a model of a bird's wingbeat,
painted with Core Graphics and baked to a sprite atlas at first use. The toast and the
starfield are drawn procedurally too.

Built for macOS 26 (Tahoe) on Apple Silicon, personal use, ad-hoc signed. No sound, no
options sheet, no network access.

## Install

You need macOS 26 on an Apple Silicon Mac and Apple's Swift compiler — either Xcode or
the Command Line Tools (`xcode-select --install`). There are no other dependencies and
no Xcode project.

```sh
git clone https://github.com/taylor01/skytoast.git
cd skytoast
./build.sh
```

`build.sh` compiles with `swiftc`, assembles `SkyToast.saver`, ad-hoc signs it, copies
it to `~/Library/Screen Savers/`, and restarts the screensaver host processes. Then:

1. Open **System Settings → Wallpaper** and click **Screen Saver…**
2. Scroll to the **Other** group at the bottom and pick **SkyToast**.

**More than one display.** The flock crosses your displays as one sky, following how
they are arranged in System Settings → Displays: a toaster that flies off the edge of
one carries on into the next. Click **Options…** beside the screen saver to choose
which corner the toasters fly in from — top right is the classic.

Because the bundle is built and signed on your own machine there is no Gatekeeper
prompt. There is no prebuilt download; it is not notarised.

To check an install without waiting for the screensaver to start, run `./verify.sh`
(see below). To try it without installing anything, run `./preview.sh`.

**Updating.** Pull and run `./build.sh` again. The restart at the end of the script
matters: macOS mmaps the `.saver` binary, so without it a rebuild silently keeps running
the previous copy. If a change still doesn't show up, switch the selection in System
Settings away from SkyToast and back.

**Uninstalling.** Pick a different screensaver, then:

```sh
rm -rf ~/Library/Screen\ Savers/SkyToast.saver
```

## Development

```sh
./preview.sh                          # run the scene in a normal window
./preview.sh --snapshot out.png       # simulate a few seconds, write a PNG, exit
./preview.sh --artsheet out.png       # whole toasters, large, on black
./preview.sh --from top-left          # fly in from another corner
./preview.sh --span 2                 # two windows onto one sky, like two displays
./preview.sh --tumble 1               # make the rare toast somersault happen every second
./wingsheet.sh out.png                # the wing artwork at eight points in the beat
./wingsheet.sh out.png --strip 24     # 24 consecutive frames, for judging motion
./wingsheet.sh out.png --zoom .38,.44,.76,.82   # four chosen poses, enlarged
./wingframe.sh out.png                # the bare joint rig as a wireframe, plus checks
./verify.sh                           # exercise the installed .saver, 20 cycles
./verify.sh 50                        # ...or more
```

`preview.sh` is the fast loop — no install, no screensaver. For anything to do with the
wings use `wingsheet.sh` instead: it paints the wing straight to a PNG in about a
second with no SpriteKit involved. The default sheet is for judging artwork; `--strip`
lays consecutive frames side by side, so a jump or a stretch where nothing moves shows
as a break in the row. The one thing it cannot show is the motion blur, which exists
only in the baked atlas — set `SKYTOAST_DUMP_ATLAS=<dir>` on any `preview.sh` run to
write the baked frames out as PNGs.

`verify.sh` loads the installed bundle the way the host does and checks the things
that are otherwise awkward to test: that `NSPrincipalClass` resolves, that a
zero-size init frame recovers, and that repeated preview instantiations (what
System Settings does while you scroll the picker) neither crash nor grow memory. It
settles at about 122 MB resident.

There is no unit test suite. `CLAUDE.md` holds the detailed design notes — why each
piece is the way it is and what has already been tried — and `flying-toasters-spec.md`
is the original requirements document.

## Layout

| Path | |
| --- | --- |
| `Sources/SkyToastView.swift` | `ScreenSaverView` subclass; bounds handling and lifecycle |
| `Sources/SkyToastScene.swift` | `SKScene`; draws the part of the sky that falls in its view |
| `Sources/Sky.swift` | the flock itself: depth model, flight path, spawning, shared by every display |
| `Sources/Settings.swift` | the flight-direction setting and its Options sheet |
| `Sources/Toaster.swift` | the toaster: body, wings, the beat's clock, bob and pitch |
| `Sources/WingSkeleton.swift` | the wingbeat and the 3D joint chain — where the wing *is* |
| `Sources/WingSkin.swift` | Core Graphics artwork over the rig — how it is *painted* |
| `Sources/ProceduralWing.swift` | bakes the skin to a motion-blurred atlas and plays it |
| `Sources/Toast.swift` | toast node and its procedural texture |
| `Sources/StarField.swift` | star generation and twinkle |
| `Sources/ToasterDesign.swift` | manifest model, discovery, validation |
| `Sources/Texture.swift` | the shared isometric projection, and `CGContext` → `SKTexture` |
| `Assets/<design>/` | a toaster design: `toaster.json` plus its images |
| `Tools/` | preview harness, wing sheet and wireframe tools, cycle test, asset repair; not part of the bundle |

## How the wings work

The wingbeat is a set of smooth periodic functions of one stroke phase — no keyframes.
What it models:

- **A travelling wave.** The forearm and hand follow the shoulder's stroke late, so the
  wing bows upward under load on the downstroke and the hand trails on the recovery.
- **A Z-fold on the upstroke.** Upper arm back, forearm forward, hand back, with the
  feather fan closing across the wrist. The wing flexes; it does not close.
- **Twist.** Slightly leading-edge-down under load, strongly the other way at the hand
  on the recovery.
- **A tilted stroke plane and a longer downstroke**, so the wingtip draws a loop and
  the power stroke takes about 58% of the beat.
- **Overlapped, cambered feathers.** Each vane is rolled a little about its own shaft
  and the section is arched, so the wing is never a flat plate.

The camera looks almost along the wingspan, so the near wing passes edge-on to the eye
twice a beat: you see its warm underside when it is raised and its white upper face
when it is down. The stroke is centred on that crossing so the wing passes it at full
speed, and each baked frame is a half-frame exposure, so the crossing is a soft swept
fan rather than a blade.

## Adding a toaster design

Drop a folder into `Assets/` containing a `toaster.json` and its images. It is picked
up at the next launch — no code change, and spawns choose at random among whatever is
present. A design that fails to validate is logged and skipped rather than taking the
screensaver down. Folders whose manifest is named `toaster.json.disabled` are earlier
experiments kept for reference; rename one to enable it.

The live design, `Assets/rigged-angel`, uses generated wings. Its manifest gives a body
image and, for each wing, a `procedural` block:

```jsonc
{
  "schemaVersion": 1,
  "name": "Rigged Angel",
  "canvas": { "width": 768, "height": 512 },   // authoring space, top-left origin
  "body":  { "src": "../classic-olive/body.png", "position": [384, 260], "pivot": [280, 235] },
  "wings": {
    "near": { "procedural": {
      "attachToBody": [360, 240], "scale": 1.15,
      "yaw": 1.991, "pitch": 0.52,              // the camera; matches the body artwork
      "upperArm": 58, "forearm": 52, "hand": 65,
      "dihedralMin": -0.70, "dihedralMax": 0.70, "dihedralBias": 0.50,
      "sweepMin": -0.35, "sweepMax": 0.05,
      "bodyHalfWidth": 40, "chordScale": 1.5, "featherWidth": 1.55
    } },
    "far":  { "procedural": { /* the same, at scale 1.0 */ } }
  },
  "flap": { "cycleMs": 400, "downstrokeFraction": 0.58, "bobPx": 4, "pitchDeg": 2,
            "topAngleDeg": -42, "bottomAngleDeg": 36 }
}
```

The `notes` array in that file explains each number. Two are easy to get wrong:
`cycleMs` must be a whole number of sixtieths of a second (333.33, 400, 450), and the
dihedral range is chosen against the camera rather than by eye.

A design can instead use wing *images* — a single sprite rotated about a hinge, named
poses crossfaded through the beat, or layered parts. That path still works and the
disabled designs show each form, but nothing live uses it:

```jsonc
"wings": {
  "near": { "src": "wing-near.png", "hingeInAsset": [78, 120],
            "attachToBody": [372, 258], "phase": 0 },
  "far":  { "src": "wing-near.png", "hingeInAsset": [78, 120],
            "attachToBody": [346, 240], "phase": 0.05, "angleOffsetDeg": 26 }
},
"animation": {
  "durationMs": 900,
  "wingAnglesDeg": [42, 30, 14, -8, -28, -42, -28, -8, 14, 30, 42, 48],
  "bobPx":        [0, -2, -4, -5, -3, 0, 2, 3, 2, 0, -1, 0],
  "pitchDeg":     [-1.5, -1, 0, 1, 1.5, 1, 0, -1, -1.5, -1, 0, -1.5]
}
```

`hingeInAsset` is where the wing pivots within its own image; `attachToBody` is where
that pivot sits on the canvas. The keyframe tracks are interpolated, not stepped. An
optional `shadow` block adds a ground shadow — off by default, since these fly against
a starfield with nothing to cast onto.

### Repairing delivered artwork

Cutouts usually arrive needing one of three distinct fixes, and applying the wrong one
damages the art. `Assets/refresh.sh /path/to/pack` applies the right one to each file:

- **Backing rectangle** — the wings arrived with an opaque grey block filling half
  the image, because the alpha was cut as a box. `Tools/cleanassets.swift` floods in
  from the borders and stops at the artwork's dark outline. Never run it on an
  already-clean cutout: it floods straight through and hollows the artwork out.
- **Interior holes** — the body's lever, lever groove and slot interiors were
  near-black and got keyed out with the background, so stars showed through the
  toaster. `Tools/fillholes.swift` finds transparent pixels the border cannot reach
  and inpaints them from their surroundings.

- **Seams between panels** — thin transparent cracks where the chrome side plate
  meets the olive shell. `Tools/closecracks.swift` closes them from the nearest solid
  pixel; `fillholes` cannot see them because each runs out to the silhouette.

All three print what they changed. Check the numbers and look at the result composited
over a loud colour — against the dark sky a one-pixel seam is invisible in a still.

## Tuning

Most of the feel lives in two places. `SkyToastScene.Depth` maps a single 0–1
distance value to scale, speed, draw order and haze — change those four lines to
alter how three-dimensional the field reads. `SkyToastScene.Flight` sets the path:
`descent` is the diagonal (`0` flies level) and `heading` is the direction, `-1`
for right-to-left as the original flew. The artwork already faces left, so flipping
`heading` mirrors it for rightward flight.

Density is `maxToasters` in `SkyToastView` (18 full-screen, 6 in preview) together
with the spawn intervals in `startSpawning()`.

The wingbeat is split. The manifest sets its rate (`flap.cycleMs`), the range of the
stroke and the body's bob and pitch. Its *character* lives in `WingBeat` in
`Sources/WingSkeleton.swift`: `wristLag` and `elbowLag` for how loose the wing is,
`foldDepth` for how far it folds on the recovery, `handSupination` for how hard the
hand rolls over. `WingAtlas.shutter` in `Sources/ProceduralWing.swift` sets the motion
blur; `0` turns it off.

## Credits

An original-art homage to Berkeley Systems' After Dark screensaver. It contains none
of the original's artwork or code. The toaster artwork under `Assets/` was generated
for this project.

## License

MIT — see `LICENSE`. Use it, change it, share it. The licence covers the code and the
artwork in this repository. Pull requests are welcome.
