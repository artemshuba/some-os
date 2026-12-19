import Screen
import SomeGraphics
import someOS

/// A replaceable root client with no input port and no window management privileges.
public enum Wallpaper: DomainProgram {
    public static let name: StaticString = "wallpaper"
    public typealias Grant = Pair<PageAllowance, Sender<Surface>>

    public static func run(_ grant: borrowing Grant) async {
        guard var page = try? grant.first.take(pages: Screen.framePages) else { return }
        let c = WindowCanvas(width: Screen.width, height: Screen.height, font: ConsoleBitmap.rows(height: 16))
        page.withMutableBytes { pixels in
            c.fill(0, 0, c.width, c.height, 0xF1ECE6, &pixels)
            for y in stride(from: 40, to: 435, by: 16) {
                for x in stride(from: 8, to: 640, by: 16) {
                    c.fill(x, y, 1, 1, 0xD5CAC0, &pixels)
                }
            }
            c.fill(0, 0, 640, 29, DesktopPalette.panel, &pixels)
            c.fill(0, 28, 640, 1, DesktopPalette.rule, &pixels)
            c.fill(16, 8, 12, 12, DesktopPalette.accent, &pixels)
            c.fill(20, 12, 4, 4, DesktopPalette.panel, &pixels)
            c.text("someOS", 36, 6, DesktopPalette.ink, &pixels)
            c.text("Workspace", 108, 6, DesktopPalette.secondary, &pixels)
            c.text("Desktop  01", 534, 6, DesktopPalette.ink, &pixels)
        }
        try? await grant.second.send(Surface(page, frame: 1))
    }
}
