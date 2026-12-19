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
            c.fill(0, 0, c.width, c.height, 0xDCE6ED, &pixels)
            for y in stride(from: 40, to: 435, by: 16) {
                for x in stride(from: 8, to: 640, by: 16) {
                    c.fill(x, y, 1, 1, 0xB9CAD5, &pixels)
                }
            }
            c.fill(0, 0, 640, 29, 0xF5F7FA, &pixels)
            c.fill(0, 28, 640, 1, 0x859BAF, &pixels)
            c.fill(16, 8, 12, 12, 0x2353A8, &pixels)
            c.fill(20, 12, 4, 4, 0xF5F7FA, &pixels)
            c.text("someOS", 36, 6, 0x20324A, &pixels)
            c.text("Workspace", 108, 6, 0x53697E, &pixels)
            c.text("Desktop  01", 534, 6, 0x20324A, &pixels)
        }
        try? await grant.second.send(Surface(page, frame: 1))
    }
}
