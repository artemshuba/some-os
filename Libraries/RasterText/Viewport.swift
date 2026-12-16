/// One boot mode. Keep at least 80 columns and 30 rows, including at the smallest size.
public struct Viewport {
    /// Dimensions in device pixels, limited before doing any arithmetic.
    public let width: Int
    public let height: Int

    /// Native glyph height and integer zoom.
    public let fontHeight: Int
    public let scale: Int

    /// Grid size and centered origin. Larger modes reserve a small margin.
    public var cellHeight: Int { fontHeight * scale }
    public var cellWidth: Int { cellHeight / 2 }
    public var columns: Int { max(80, width / cellWidth - 4) }
    public var rows: Int { max(30, height / cellHeight - 2) }
    public var left: Int { (width - columns * cellWidth) / 2 }
    public var top: Int { (height - rows * cellHeight) / 2 }

    /// Reject a mode outside the supported viewport before sizing either surface.
    public init?(width: Int, height: Int) {
        guard (640...3840).contains(width), (480...2160).contains(height) else { return nil }

        self.width = width
        self.height = height
        let capacity = min(width / 40, height / 30)
        let preferred = min(width / 50, height / 33)
        let target = min(capacity, max(16, preferred))
        scale = target >= 64 ? 2 : 1
        fontHeight = target >= 32 ? 32 : target >= 24 ? 24 : target >= 20 ? 20 : 16
    }
}
