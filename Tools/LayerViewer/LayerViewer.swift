import AppKit

/// An optional window, or a headless capture on the build host.
@main
@MainActor
final class LayerViewer: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    static func main() throws {
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--verify" {
            let directory = URL(fileURLWithPath: CommandLine.arguments[2])
            try Canvas.verify(at: directory)
            try TimingProbe.verify(at: directory)
            return
        }

        let application = NSApplication.shared
        let viewer = LayerViewer()
        application.setActivationPolicy(.regular)
        application.delegate = viewer
        withExtendedLifetime(viewer) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(
            contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "someOS — Postcards"
        window.contentMinSize = rect.size
        window.contentView = LayerView(frame: rect)
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
        self.window = window
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
