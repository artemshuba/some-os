import Screen
import SomeGraphics
import someOS

/// A replaceable root client with no input port and no window management privileges.
public enum Wallpaper: DomainProgram {
    public static let name: StaticString = "wallpaper"
    public typealias Grant = Pair<ScreenMode, Pair<PageAllowance, Sender<Surface>>>

    public static func run(_ grant: borrowing Grant) async {
        guard var page = try? grant.second.first.take(pages: grant.first.pages) else { return }
        let c = WindowCanvas(
            width: grant.first.width, height: grant.first.height, font: ConsoleBitmap.rows(height: 16))
        page.withMutableBytes { pixels in
            c.fill(0, 0, c.width, c.height, 0xF1ECE6, &pixels)
            for y in stride(from: 40, to: grant.first.size.stripTop, by: 16) {
                for x in stride(from: 8, to: c.width, by: 16) {
                    c.fill(x, y, 1, 1, 0xD5CAC0, &pixels)
                }
            }
            c.fill(0, 0, c.width, 29, DesktopPalette.panel, &pixels)
            c.fill(0, 28, c.width, 1, DesktopPalette.rule, &pixels)
            c.fill(16, 8, 12, 12, DesktopPalette.accent, &pixels)
            c.fill(20, 12, 4, 4, DesktopPalette.panel, &pixels)
            c.text("someOS", 36, 6, DesktopPalette.ink, &pixels)
            c.text("Workspace", 108, 6, DesktopPalette.secondary, &pixels)
            c.text("Desktop  01", c.width - 106, 6, DesktopPalette.ink, &pixels)
        }
        try? await grant.second.second.send(Surface(page, frame: 1))
    }
}
