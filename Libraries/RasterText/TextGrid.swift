/// A fixed viewport with a ring of rows. A full last column wraps only on the next printable byte.
public struct TextGrid {
    /// Color roles shared by all faces.
    public enum Tone: UInt8, Sendable {
        case log
        case text
        case prompt
        case bird
        case rule
    }

    /// One printable character and its palette entry.
    struct Cell {
        var byte: UInt8 = 32
        var tone: Tone = .text
    }

    /// Visible size in cells.
    public let columns: Int
    public let rows: Int

    /// The insertion point. A full line keeps the cursor on its last cell.
    public private(set) var row = 0
    public private(set) var column = 0

    private var cells: [Cell]
    private var first = 0

    /// Creates a blank screen.
    public init(columns: Int, rows: Int) {
        precondition(columns > 0 && rows > 0)
        self.columns = columns
        self.rows = rows
        cells = Array(repeating: Cell(), count: columns * rows)
    }

    /// Applies a byte from the same stream the serial port receives, before CRLF translation.
    public mutating func write(_ byte: UInt8, tone: Tone) {
        switch byte {
        case 8:
            if column > 0 {
                column -= 1
            } else if row > 0 {
                row -= 1
                column = columns - 1
            }
        case 10: advance()
        case 13: column = 0
        case 32...126:
            put(byte, tone: tone)
        default: break
        }
    }

    /// Places a compiled font slot. Raw input bytes above ASCII never enter this path.
    public mutating func put(_ glyph: UInt8, tone: Tone) {
        precondition(glyph >= 32 && Int(glyph) < 32 + RasterFont.glyphCount)
        if column == columns { advance() }
        cells[index(column, row)] = Cell(byte: glyph, tone: tone)
        column += 1
    }

    /// The cell at visible coordinates.
    subscript(x: Int, y: Int) -> Cell { cells[index(x, y)] }

    private func index(_ x: Int, _ y: Int) -> Int {
        ((first + y) % rows) * columns + x
    }

    private mutating func advance() {
        column = 0
        if row + 1 < rows {
            row += 1
            return
        }

        first = (first + 1) % rows
        for x in 0..<columns {
            cells[index(x, row)] = Cell()
        }
    }
}
