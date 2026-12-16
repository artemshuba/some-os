/// Paints a single retained B8G8R8X8 surface. Only changed cells and the cursor need redrawing.
public struct TextRaster {
    /// A warm, dark canvas and role-specific ink colors, in RGB order.
    static let background: UInt32 = 0x151619
    static let log: UInt32 = 0xECA577
    static let text: UInt32 = 0xFFBD8C
    static let bird: UInt32 = 0xFF713E
    static let rule: UInt32 = 0x955238
    static let prompt: UInt32 = 0xFF824E

    private let view: Viewport
    private let font: RasterFont
    private var previous: [UInt32] = []

    /// Uses an exact strike, zoomed by an integer factor for large displays.
    public init(view: Viewport, font: RasterFont) {
        precondition(font.height == view.fontHeight && font.width * 2 == font.height)
        self.view = view
        self.font = font
    }

    /// Updates the same surface on each call. The tail of its last page is outside the viewport.
    public mutating func draw(_ grid: TextGrid, cursor: Bool, into pixels: inout MutableSpan<UInt8>) {
        precondition(pixels.count >= view.width * view.height * 4)
        precondition(grid.columns == view.columns && grid.rows == view.rows)

        if previous.isEmpty {
            previous = Array(repeating: 32, count: grid.columns * grid.rows)
            for pixel in 0..<(view.width * view.height) {
                store(Self.background, at: pixel, in: &pixels)
            }
        }

        for y in 0..<grid.rows {
            for x in 0..<grid.columns {
                let cell = grid[x, y]
                let caret = cursor && y == grid.row && x == min(grid.column, grid.columns - 1)
                let key = UInt32(cell.byte) | UInt32(cell.tone.rawValue) << 8 | (caret ? 65536 : 0)
                let index = y * grid.columns + x
                guard previous[index] != key else { continue }

                previous[index] = key
                paint(cell, at: x, y, caret: caret, into: &pixels)
            }
        }
    }

    private func paint(
        _ cell: TextGrid.Cell, at column: Int, _ row: Int, caret: Bool, into pixels: inout MutableSpan<UInt8>
    ) {
        let color: UInt32
        switch cell.tone {
        case .log: color = Self.log
        case .text: color = Self.text
        case .prompt: color = Self.prompt
        case .bird: color = Self.bird
        case .rule: color = Self.rule
        }

        let left = view.left + column * view.cellWidth
        let top = view.top + row * view.cellHeight
        for y in 0..<view.cellHeight {
            let start = (top + y) * view.width + left
            for x in 0..<view.cellWidth {
                let ink = font.ink(cell.byte, x: x / view.scale, y: y / view.scale)
                let underline = caret && y >= view.cellHeight - 2 * view.scale
                store(underline ? Self.prompt : blend(color, ink), at: start + x, in: &pixels)
            }
        }
    }

    private func blend(_ color: UInt32, _ ink: UInt8) -> UInt32 {
        if ink == 0 { return Self.background }
        if ink == 255 { return color }

        let alpha = UInt32(ink)
        var rgb: UInt32 = 0
        for shift in stride(from: 0, through: 16, by: 8) {
            let foreground = (color >> shift) & 255
            let background = (Self.background >> shift) & 255
            rgb |= ((foreground * alpha + background * (255 - alpha) + 127) / 255) << shift
        }
        return rgb
    }

    private func store(_ color: UInt32, at pixel: Int, in bytes: inout MutableSpan<UInt8>) {
        let offset = pixel * 4
        bytes[offset] = UInt8(truncatingIfNeeded: color)
        bytes[offset + 1] = UInt8(truncatingIfNeeded: color >> 8)
        bytes[offset + 2] = UInt8(truncatingIfNeeded: color >> 16)
        bytes[offset + 3] = 0
    }
}
