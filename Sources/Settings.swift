import AppKit
import ScreenSaver

/// The one thing a user can choose: which corner the flock flies in from.
enum Settings {
    private static let module =
        Bundle(for: SkyToastView.self).bundleIdentifier ?? "com.rtaylor.SkyToast"
    private static let directionKey = "flightDirection"

    private static var defaults: UserDefaults? { ScreenSaverDefaults(forModuleWithName: module) }

    static var direction: FlightDirection {
        get {
            defaults?.string(forKey: directionKey).flatMap(FlightDirection.init(rawValue:))
                ?? .fromTopRight
        }
        set {
            defaults?.set(newValue.rawValue, forKey: directionKey)
            defaults?.synchronize()
        }
    }
}

/// The Options sheet System Settings shows. Built in code: there is no nib, and no
/// Xcode project to compile one.
final class ConfigureSheet: NSObject {
    static let shared = ConfigureSheet()

    private(set) lazy var window: NSWindow = makeWindow()
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)

    /// Called each time the sheet is about to be shown, so it opens on the saved value.
    func prepare() -> NSWindow {
        let window = self.window
        popup.selectItem(at: FlightDirection.allCases.firstIndex(of: Settings.direction) ?? 0)
        return window
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 150),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.title = "SkyToast"
        window.isReleasedWhenClosed = false

        let label = NSTextField(labelWithString: "Toasters fly in from:")
        popup.addItems(withTitles: FlightDirection.allCases.map(\.title))

        let note = NSTextField(wrappingLabelWithString:
            "With more than one display, the flock crosses them as one sky, "
            + "following how the displays are arranged.")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor

        let ok = NSButton(title: "OK", target: self, action: #selector(save))
        ok.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(dismiss))
        cancel.keyEquivalent = "\u{1b}"

        let choice = NSStackView(views: [label, popup])
        choice.orientation = .horizontal
        let buttons = NSStackView(views: [NSView(), cancel, ok])
        buttons.orientation = .horizontal

        let stack = NSStackView(views: [choice, note, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: 380),
            buttons.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20),
        ])
        window.contentView = content
        return window
    }

    @objc private func save() {
        let index = max(0, popup.indexOfSelectedItem)
        let direction = FlightDirection.allCases[min(index, FlightDirection.allCases.count - 1)]
        Settings.direction = direction
        Sky.apply(direction: direction)
        dismiss()
    }

    @objc private func dismiss() {
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.close()
        }
    }
}
