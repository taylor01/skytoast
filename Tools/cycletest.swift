import AppKit
import ScreenSaver

// Loads the *installed* .saver the way the screensaver host does and churns through
// preview instantiations, which is what System Settings does while you scroll the
// picker. Checks the definition-of-done items that can be checked without taking
// over the display: principal class resolves, a zero-size init frame recovers, and
// repeated activate/deactivate cycles neither crash nor grow memory.
//
//   ./verify.sh          20 cycles
//   ./verify.sh 50       50 cycles

func residentMB() -> Double {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("FAILED: \(message)\n".utf8))
    exit(1)
}

let cycles = Int(CommandLine.arguments.dropFirst().first ?? "") ?? 20

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let path = NSString(string: "~/Library/Screen Savers/SkyToast.saver").expandingTildeInPath
guard let bundle = Bundle(path: path) else { fail("no bundle at \(path) — run ./build.sh first") }
guard bundle.load() else { fail("bundle.load() failed") }
guard let saverClass = bundle.principalClass as? ScreenSaverView.Type else {
    fail("NSPrincipalClass did not resolve to a ScreenSaverView: \(String(describing: bundle.principalClass))")
}
print("principal class resolved: \(saverClass)")

let frame = NSRect(x: 0, y: 0, width: 800, height: 500)
let window = NSWindow(contentRect: frame, styleMask: [.borderless],
                      backing: .buffered, defer: false)
window.orderFront(nil)

// The host sometimes passes a zero-size frame; the view should recover a real size.
autoreleasepool {
    guard let view = saverClass.init(frame: .zero, isPreview: true) else { fail("zero-frame init returned nil") }
    window.contentView = view
    view.startAnimation()
    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
    if view.bounds.isEmpty { fail("bounds still empty after being shown") }
    print("zero-size init recovered to \(view.bounds.size)")
    view.stopAnimation()
    window.contentView = nil
}

// Each cycle needs its own autorelease pool, otherwise the views pile up in the
// outer pool and flat memory use looks like a leak.
var settled = 0.0
for cycle in 1...cycles {
    autoreleasepool {
        guard let view = saverClass.init(frame: frame, isPreview: true) else { fail("init failed on cycle \(cycle)") }
        window.contentView = view
        view.startAnimation()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        view.stopAnimation()
        window.contentView = nil
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    // Ignore the first few cycles: the shared procedural textures are built once,
    // on first use, and that one-time cost is not growth.
    if cycle == 3 { settled = residentMB() }
    if cycle % 5 == 0 { print(String(format: "cycle %3d  rss %.1f MB", cycle, residentMB())) }
}

let growth = residentMB() - settled
print(String(format: "steady-state %.1f MB -> %.1f MB over %d cycles (%+.2f MB)",
             settled, residentMB(), cycles - 3, growth))
if growth > 4 { fail(String(format: "memory grew %.1f MB across preview cycles", growth)) }

// The real screensaver path: full size, not a preview.
autoreleasepool {
    guard let view = saverClass.init(frame: NSRect(x: 0, y: 0, width: 1920, height: 1080),
                                     isPreview: false) else { fail("non-preview init failed") }
    window.contentView = view
    view.startAnimation()
    RunLoop.current.run(until: Date().addingTimeInterval(2))
    view.stopAnimation()
    window.contentView = nil
}
print("non-preview instance ran clean")
print("ALL CHECKS PASSED")
