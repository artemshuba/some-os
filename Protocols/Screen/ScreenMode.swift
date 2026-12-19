import SomeGraphics
import someOS

/// The first scanout, in pixels. Bound each axis before forming a byte or page count.
public struct ScreenMode: BitwiseCopyable, Equatable, Transferable {
    /// Largest supported allocation, rounded up to whole pages.
    public static var maximumPages: Int {
        pages(width: DesktopSize.maximumWidth, height: DesktopSize.maximumHeight)
    }

    public let size: DesktopSize
    public var width: Int { size.width }
    public var height: Int { size.height }

    /// Pages of one surface or attached frame, including the final partial page.
    public var pages: Int { Self.pages(width: width, height: height) }

    /// The fixed mode of the direct-boot demonstration.
    public static var demo: ScreenMode {
        guard let mode = ScreenMode(width: Screen.width, height: Screen.height) else {
            preconditionFailure("invalid demonstration dimensions")
        }
        return mode
    }

    /// Accepts non-standard aspect ratios and dimensions within the supported envelope.
    public init?(width: Int, height: Int) {
        guard let size = DesktopSize(width: width, height: height) else { return nil }
        self.size = size
    }

    private static func pages(width: Int, height: Int) -> Int {
        (width * height * Screen.pixelByteCount + PageBuffer.pageByteCount - 1) / PageBuffer.pageByteCount
    }
}
