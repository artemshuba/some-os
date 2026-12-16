import someOS

/// The first scanout, in pixels. Bound each axis before forming a byte or page count.
public struct ScreenMode: BitwiseCopyable, Equatable, Transferable {
    /// Largest supported allocation, rounded up to whole pages.
    public static var maximumPages: Int { pages(width: maximumWidth, height: maximumHeight) }

    private static let maximumWidth = 3840
    private static let maximumHeight = 2160

    /// Size of each tightly packed row and number of rows.
    public let width: Int
    public let height: Int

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
        guard (640...Self.maximumWidth).contains(width), (480...Self.maximumHeight).contains(height) else {
            return nil
        }
        self.width = width
        self.height = height
    }

    private static func pages(width: Int, height: Int) -> Int {
        (width * height * Screen.pixelByteCount + PageBuffer.pageByteCount - 1) / PageBuffer.pageByteCount
    }
}
