import AppKit
import ApplicationServices

/// One guest pixel per point where possible. Keep the title and all four edges visible.
func fittedFrame(_ pixels: CGSize, in screen: CGRect, title: CGFloat) -> CGRect {
    let scale = min(1, screen.width / pixels.width, (screen.height - title) / pixels.height)
    let width = floor(pixels.width * scale)
    let height = floor(pixels.height * scale) + title
    return CGRect(
        x: floor(screen.midX - width / 2), y: floor(screen.midY - height / 2),
        width: width, height: height)
}

func place(_ window: AXUIElement, _ frame: CGRect) -> Bool {
    var size = frame.size
    var origin = frame.origin
    guard let extent = AXValueCreate(.cgSize, &size), let point = AXValueCreate(.cgPoint, &origin) else {
        return false
    }
    guard AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent) == .success else {
        return false
    }
    return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, point) == .success
}

func isStandardWindow(_ window: AXUIElement) -> Bool {
    var subrole: CFTypeRef?
    return AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subrole) == .success
        && (subrole as? String) == kAXStandardWindowSubrole
}

@MainActor
func fit(_ pid: pid_t, _ pixels: CGSize) -> Bool {
    guard AXIsProcessTrusted() else {
        fputs("Automatic sizing needs Accessibility access. Drag a QEMU corner to fit manually.\n", stderr)
        return true
    }
    let application = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(application, 0.4)
    let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
    let title = NSWindow.frameRect(forContentRect: .zero, styleMask: style).height
    let deadline = ProcessInfo.processInfo.systemUptime + 4
    while ProcessInfo.processInfo.systemUptime < deadline {
        Thread.sleep(forTimeInterval: 0.1)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value) == .success,
            let windows = value as? [AXUIElement], let window = windows.first(where: isStandardWindow),
            let primary = NSScreen.screens.first
        else { continue }
        var resizable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &resizable) == .success,
            resizable.boolValue
        else { continue }

        // Accessibility uses the top left of the primary screen as its origin.
        var position: CFTypeRef?
        var point = CGPoint.zero
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
            let position, CFGetTypeID(position) == AXValueGetTypeID(),
            AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point)
        else { continue }
        let start = CGPoint(x: point.x, y: primary.frame.maxY - point.y - 1)
        let screen = NSScreen.screens.first { $0.frame.contains(start) } ?? primary
        var visible = screen.visibleFrame
        visible.origin.y = primary.frame.maxY - visible.maxY
        if place(window, fittedFrame(pixels, in: visible, title: title)) { return true }
    }
    return false
}

@main
enum DesktopWindow {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.dropFirst() == ["--self-test"] {
            let screen = CGRect(x: -1440, y: 30, width: 1440, height: 840)
            let normal = fittedFrame(CGSize(width: 1280, height: 720), in: screen, title: 32)
            precondition(normal == CGRect(x: -1360, y: 74, width: 1280, height: 752))
            let small = fittedFrame(CGSize(width: 640, height: 480), in: screen, title: 32)
            precondition(small.width == 640 && small.height == 512)
            let large = fittedFrame(CGSize(width: 1920, height: 1080), in: screen, title: 32)
            precondition(screen.contains(large) && large.height == 840 && large.width == 1436)
        } else {
            guard arguments.count == 4, let pid = pid_t(arguments[1]), pid > 0,
                let width = Int(arguments[2]), let height = Int(arguments[3]), width > 0, height > 0
            else { exit(2) }
            if !fit(pid, CGSize(width: width, height: height)) { exit(1) }
        }
    }
}
