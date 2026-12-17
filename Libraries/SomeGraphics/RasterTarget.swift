/// Layout of borrowed image bytes, in top-to-bottom row order.
public struct RasterTarget {
    /// The destination's interpretation of byte three.
    public enum Format {
        /// Opaque display pixels with a zero filler byte.
        case bgrx8
        /// Blue, green and red already multiplied by alpha.
        case premultipliedBGRA8
    }

    /// Visible columns.
    public let width: Int

    /// Visible rows.
    public let height: Int

    /// Distance between successive row starts in bytes.
    public let rowBytes: Int

    /// Channel representation.
    public let format: Format

    /// Describes a destination. Each draw checks it against the actual loan.
    public init(width: Int, height: Int, rowBytes: Int, format: Format) {
        self.width = width
        self.height = height
        self.rowBytes = rowBytes
        self.format = format
    }

    /// The last row needs only its visible bytes. Division avoids overflowing a product or sum.
    static func fits(width: Int, height: Int, pitch: Int, stride: Int, count: Int) -> Bool {
        guard width > 0, height > 0, width <= count / stride else { return false }

        let visible = width * stride
        guard pitch >= visible else { return false }

        return height - 1 <= (count - visible) / pitch
    }

    /// Whether all pixels are addressable within the span.
    func fits(_ count: Int) -> Bool {
        Self.fits(width: width, height: height, pitch: rowBytes, stride: 4, count: count)
    }
}
