import AppKit
import ScreenSaver
import SpriteKit

/// The `ScreenSaverView` subclass macOS instantiates — one per display.
///
/// It owns nothing but an `SKView`. SpriteKit drives its own frame updates once a
/// scene is presented, so `animateOneFrame()` stays empty; adding a second timer
/// alongside SpriteKit's loop would just fight it.
@objc(SkyToastView)
final class SkyToastView: ScreenSaverView {
    private var skView: SKView?
    private var scene: SkyToastScene?

    private var maxToasters: Int { isPreview ? 6 : 18 }
    private var starCount: Int { isPreview ? 90 : 200 }

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        wantsLayer = true
        layer?.backgroundColor = SkyToastScene.skyColor.cgColor
        animationTimeInterval = 1.0 / 60.0
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.backgroundColor = SkyToastScene.skyColor.cgColor
        animationTimeInterval = 1.0 / 60.0
    }

    // MARK: - Lifecycle

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }

        // The host sometimes hands us a zero-size frame on init. Once bounds is
        // non-empty, take it at face value and stop second-guessing it.
        if bounds.isEmpty {
            setFrameSize(NSScreen.main?.frame.size ?? CGSize(width: 1920, height: 1080))
        }
        setUpSceneIfNeeded()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { tearDown() }
    }

    override func startAnimation() {
        super.startAnimation()
        setUpSceneIfNeeded()
        skView?.isPaused = false
    }

    /// System Settings builds and discards these views repeatedly for the picker
    /// thumbnail, so teardown has to actually release the scene — otherwise each
    /// preview leaves another `SKScene` behind.
    override func stopAnimation() {
        super.stopAnimation()
        tearDown()
    }

    override func layout() {
        super.layout()
        skView?.frame = bounds
        scene?.size = bounds.size
    }

    override func animateOneFrame() {
        super.animateOneFrame()
    }

    override var hasConfigureSheet: Bool { true }
    override var configureSheet: NSWindow? { ConfigureSheet.shared.prepare() }

    // MARK: - Scene

    private func setUpSceneIfNeeded() {
        guard skView == nil, !bounds.isEmpty else { return }

        let skView = SKView(frame: bounds)
        skView.autoresizingMask = [.width, .height]
        skView.ignoresSiblingOrder = true
        skView.allowsTransparency = false
        skView.preferredFramesPerSecond = 60
        addSubview(skView)

        // Every display draws from one sky, so the flock crosses from one to the next.
        // The settings thumbnail is not a display and keeps a small sky of its own.
        let scene = SkyToastScene(size: bounds.size,
                                  maxToasters: maxToasters,
                                  starCount: starCount,
                                  sky: isPreview ? nil : Sky.shared())
        skView.presentScene(scene)

        self.skView = skView
        self.scene = scene
    }

    private func tearDown() {
        scene?.removeAllActions()
        scene?.removeAllChildren()
        skView?.presentScene(nil)
        skView?.removeFromSuperview()
        scene = nil
        skView = nil
    }
}
