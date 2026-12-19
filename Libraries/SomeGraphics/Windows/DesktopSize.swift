/// A validated physical extent. This profile uses one logical unit per backing pixel.
public struct DesktopSize: BitwiseCopyable, Equatable, Sendable {
    public static let maximumWidth = 3840
    public static let maximumHeight = 2160
    public static var demo: DesktopSize { DesktopSize(640, 480) }

    public let width: Int
    public let height: Int
    public var byteCount: Int { width * height * 4 }
    public var stripTop: Int { height - 44 }
    public var workArea: WindowFrame { WindowFrame(10, 38, width - 20, height - 90) }

    public init?(width: Int, height: Int) {
        guard (640...Self.maximumWidth).contains(width), (480...Self.maximumHeight).contains(height) else {
            return nil
        }
        self.init(width, height)
    }

    private init(_ width: Int, _ height: Int) {
        self.width = width
        self.height = height
    }

    func tab(_ owner: LayerID.Owner) -> WindowFrame {
        WindowFrame(owner == .front ? 16 : 164, stripTop + 7, 138, 30)
    }

    /// Keep a usable terminal and a compact inspector side by side, including on narrow modes.
    var initialWindows: [WindowRecord] {
        let extra = width - Self.demo.width
        let terminal = 300 + min(340, extra * 3 / 5)
        let system = 268 + min(92, extra / 5)
        let gap = 16 + min(32, extra / 12)
        let left = (width - terminal - system - gap) / 2 + 4
        let tall = 238 + min(214, (height - Self.demo.height) / 2)
        let top = 72 + (height - Self.demo.height - (tall - 238)) / 2
        return [
            WindowRecord(WindowFrame(left + terminal + gap, top + 54, system, 244), self),
            WindowRecord(WindowFrame(left, top, terminal, tall), self),
        ]
    }
}
