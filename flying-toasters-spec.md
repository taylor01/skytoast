# Flying Toasters Screensaver for macOS — Build Spec

## Goal

Build a native macOS screensaver (`.saver` bundle) that recreates the Berkeley Systems "Flying Toasters" screensaver (After Dark, 1989): winged toasters flying across a starfield, occasionally trailing pieces of toast. Modern implementation, personal use on macOS 26 (Tahoe), Apple Silicon.

This is an homage/parody built from scratch with original art and code. Do not use or reference any original Berkeley Systems assets, code, or trademarked names in the bundle identifier or product name. Name the project something like `SkyToast` or `WingedToaster` internally; the visual concept (winged toasters + starfield + flying toast) is what matters, not copying Berkeley Systems' actual sprite art or branding.

## Target environment

- macOS 26 (Tahoe), Apple Silicon (arm64). No need to support Intel or older OS versions.
- Personal use only. Ad-hoc code signing is sufficient (`codesign --force --sign -`). No notarization, no Developer ID, no distribution outside this machine.
- Built and tested with `swiftc` directly or a simple shell build script. Xcode project is optional but acceptable if it's simpler to scaffold; a plain `swiftc`-based build script is preferred for fast iteration.

## Architecture

- Language: Swift 5+
- Framework: `ScreenSaver` framework, subclassing `ScreenSaverView`
- Rendering: SpriteKit (`SKView` embedded in the `ScreenSaverView`, or `SKScene` driving an `SKView` subview). SpriteKit is preferred over raw Core Animation/Core Graphics for this because sprite pooling, physics-lite motion, and particle emitters (starfield) are native to it and will save implementation time.
- No external dependencies, no SPM packages. Keep this to Foundation, AppKit, ScreenSaver, SpriteKit only.

## Bundle structure

```
SkyToast.saver/
  Contents/
    Info.plist
    MacOS/
      SkyToast          (compiled binary)
    Resources/
      (any texture atlases or programmatically-generated assets — see Assets section)
```

Standard `ScreenSaverView` bundle conventions: principal class subclasses `ScreenSaverView`, `Info.plist` declares `NSPrincipalClass`.

## Visual spec

### Toasters
- Simple, recognizable chrome/silver toaster body (rounded rectangle with two slots on top, small feet) with a pair of cartoon wings (bird-like, flapping) attached to the sides.
- Since we have no sprite sheet assets to import, draw the toaster and wings procedurally using SpriteKit shape nodes / Core Graphics-rendered textures generated at runtime (draw once into an `NSImage`/`CGContext`, convert to `SKTexture`, reuse across all toaster instances). Do not hand-place pixel art — generate it in code so there's no asset pipeline to manage.
- Wing flap: 3-frame cycle (up, mid, down) achieved via simple affine transform (vertical scale/shear on a wing shape) rather than true frame-by-frame textures, animated with `SKAction.repeatForever` on a timed cycle (~8-12 flaps/sec, slightly randomized per-instance so toasters don't flap in unison).
- Color: brushed metal look is a stretch goal (gradient fill from light gray to darker gray, or a `SKShader` with a simple fresnel/gradient effect). A flat gray/silver rounded-rect is an acceptable baseline; add gradient shading if time allows.

### Toast
- Simple rounded-square toast shape (tan/golden-brown fill, slightly darker border) with a wavy top edge to suggest a slice.
- Toast pieces occasionally eject from a toaster's slots and drift/fall behind it with slight independent rotation and a trailing motion (slower horizontal velocity than the toaster, slight gravity-like downward drift).
- Not every toaster carries toast. Randomize: ~30% of active toasters periodically pop out a toast piece (every 4-8 seconds, randomized) which then animates away and is removed after leaving the visible bounds.

### Starfield background
- Solid black (or very dark navy, `#020208`) background.
- Stars: small white/light-blue circles or single-pixel-scale points, varying size (1-3pt) and brightness (opacity 0.3-1.0), using an `SKEmitterNode` or a pooled array of static `SKShapeNode`/`SKSpriteNode` stars distributed randomly across the scene at setup.
- Optional subtle twinkle: slowly oscillate opacity on a random subset of stars via `SKAction`. Keep this cheap; do not animate every star every frame if it's a large field (target 150-250 stars total).
- Stars are static (do not scroll/parallax) to match the original's feel: the toasters move, the sky doesn't.

### Motion / flight pattern
- Toasters spawn off-screen from the left edge (matching the original's left-to-right flight) at randomized vertical positions, and exit off the right edge, then are despawned/pooled.
- Randomize per-toaster: vertical position, horizontal speed (a base speed ± 30% variance), slight sinusoidal vertical bob (small amplitude, low frequency) to avoid perfectly straight-line motion, and slight scale variance (0.8x-1.3x) to suggest depth/distance.
- Spawn rate: new toaster every 1.5-4 seconds (randomized interval), capped at a max of ~8-10 concurrent toasters on screen to avoid clutter and keep frame rate stable.
- Z-ordering: randomize each toaster's z-position/render order slightly per spawn so overlapping toasters don't always draw in the same order.

### Multi-monitor
- Support one `ScreenSaverView` instance per display (this is how macOS invokes screensavers) with independent random seeds, so each screen has its own independent toaster population rather than mirrored/identical motion.

### Performance targets
- Target 60fps on Apple Silicon, but do not over-engineer: SpriteKit with ~10 toasters + ~200 stars is trivially light. Prioritize correctness and stability over micro-optimization.
- Must not leak `SKView`/`SKScene` instances across preview-mode re-inits (System Settings repeatedly instantiates the view for the thumbnail preview; ensure `stopAnimation`/`deinit` tear down cleanly).

## ScreenSaverView implementation notes (address these known Tahoe-era issues proactively)

1. **Zero-size frame on init.** `init(frame:isPreview:)` sometimes receives a zero-size `NSRect`, and separately, the host may pass bounds in backing pixels rather than points on Retina displays. On `viewDidMoveToWindow` / `viewWillMove(toWindow:)`, if `bounds.isEmpty`, force `setFrameSize(NSScreen.main?.frame.size ?? CGSize(width: 1920, height: 1080))`. Once bounds becomes non-empty, don't fight it further; just proceed to set up the `SKView` at that size.
2. **Preview mode re-instantiation.** System Settings' screensaver picker creates and destroys `ScreenSaverView` instances repeatedly for thumbnails. Ensure `SKView`/`SKScene` setup is idempotent and `stopAnimation()` fully releases the scene (set `skView.presentScene(nil)`, nil out strong references) so repeated previews don't pile up resources.
3. **isPreview flag reliability.** Don't over-trust `isPreview`; in preview mode, keep the same rendering path but it's fine to reduce toaster count (e.g. cap at 3) for a lighter, still-representative thumbnail.
4. **animateOneFrame vs SpriteKit's own run loop.** Since SpriteKit drives its own frame updates once presented in an `SKView`, `animateOneFrame()`/`drawRect:` from the legacy `ScreenSaverView` API are largely unused, just call `super` and let `SKView` handle rendering. Do not implement a redundant Core Animation timer alongside SpriteKit's loop.
5. **hasConfigureSheet.** Optional: implement a minimal configure sheet (toaster density slider, or none at all) via `hasConfigureSheet` / `configureSheet`. If skipped, return `false` / `nil`. Given no strong requirement here, skip the config sheet entirely and hardcode reasonable defaults — this is a personal screensaver, not a shipped product.

## Build & install workflow

Provide a `build.sh` that:
1. Compiles the Swift sources with `swiftc` targeting arm64, linking `ScreenSaver` and `SpriteKit`/`AppKit` frameworks, producing the executable.
2. Assembles the `.saver` bundle structure (`Contents/MacOS`, `Contents/Resources`, `Info.plist`).
3. Ad-hoc code-signs the bundle (`codesign --force --deep --sign - SkyToast.saver`).
4. Copies the bundle to `~/Library/Screen Savers/`.
5. Runs `killall legacyScreenSaver 2>/dev/null; killall ScreenSaverEngine 2>/dev/null || true` so the next preview/activation picks up the fresh build instead of the mmap'd stale one.

Provide a short `README.md` (or inline comments in `build.sh`) noting: after rebuilding, either re-run `build.sh` (which kills the stale process) or toggle Wallpaper settings → screensaver selection away and back to force a reload.

## File/code organization

Keep this simple, no need to over-modularize:
- `Sources/SkyToastView.swift` — the `ScreenSaverView` subclass, frame/bounds handling, `SKView` setup, lifecycle (`startAnimation`/`stopAnimation`).
- `Sources/SkyToastScene.swift` — the `SKScene` subclass: spawn timer, toaster pool, star field setup, scene update loop.
- `Sources/Toaster.swift` — toaster node class/factory: procedural texture generation, wing animation, toast-ejection logic.
- `Sources/Toast.swift` — toast node class/factory: procedural texture generation, drift/fall motion.
- `Sources/StarField.swift` — star generation and optional twinkle.
- `Info.plist`
- `build.sh`

## Explicitly out of scope

- No sound.
- No user-facing preferences UI/configure sheet (hardcode density, speed, colors).
- No support for Intel Macs or macOS versions prior to Tahoe.
- No App Store / notarized distribution packaging.
- No networking, no telemetry, no external asset downloads.

## Definition of done

- `build.sh` runs cleanly and installs the `.saver` to `~/Library/Screen Savers/`.
- Selecting it in System Settings → Wallpaper → Screen Saver shows a live, animated preview thumbnail with toasters flying and a starfield.
- Activating the actual screensaver (idle timeout or hot corner) runs it full-screen without crashing, at stable frame rate, across repeated activate/deactivate cycles (no resource leak/crash after e.g. 10 cycles).
- Works correctly if multiple displays are connected (independent instance per screen).
