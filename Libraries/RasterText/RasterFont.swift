/// One fixed-pitch face. Ink is a linear coverage byte, independent of screen colors.
public struct RasterFont {
    /// Printable ASCII, fifteen block elements and one horizontal rule.
    public static let glyphCount = 111

    /// Cell dimensions in source pixels.
    public let width: Int
    public let height: Int

    /// Row-major alpha masks, starting at space, followed by the internal symbols.
    private let coverage: [UInt8]

    /// Expands the build's left-aligned masks once, before the first frame.
    public init(height: Int, rows: [UInt16]) {
        precondition((2...32).contains(height) && rows.count == Self.glyphCount * height)
        let width = height / 2
        var pixels: [UInt8] = []
        pixels.reserveCapacity(rows.count * width)

        for row in rows {
            for x in 0..<width {
                pixels.append(row & (0x8000 >> x) == 0 ? 0 : 255)
            }
        }

        self.init(width: width, height: height, coverage: pixels)
    }

    /// Accepts pre-rendered masks including antialiased glyphs.
    public init(width: Int, height: Int, coverage: [UInt8]) {
        precondition((1...64).contains(width) && (1...64).contains(height))
        precondition(coverage.count == width * height * Self.glyphCount)
        self.width = width
        self.height = height
        self.coverage = coverage
    }

    /// Opacity of a pixel within a printable cell.
    func ink(_ byte: UInt8, x: Int, y: Int) -> UInt8 {
        coverage[((Int(byte) - 32) * height + y) * width + x]
    }
}
