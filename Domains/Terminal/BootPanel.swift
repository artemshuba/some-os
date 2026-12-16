import RasterText

/// A text panel in the normal scroll ring. The 32-column bird and all six fields fit in 80 columns.
enum BootPanel {
    /// Left inset, gap after the bird and width reserved for each field label.
    private static let inset = 2
    private static let gap = 6
    private static let labelWidth = 16
    private static let ruleWidth = 30
    private static let firstField = 5

    /// Write one line at a time so a repeated request can start at the bottom of the screen.
    static func write(_ info: BootInfo, to grid: inout TextGrid) {
        let fields = info.fields
        grid.write(10, tone: .text)

        for (row, glyphs) in ConsoleBitmap.bird().enumerated() {
            spaces(inset, to: &grid)
            for glyph in glyphs { grid.put(glyph, tone: .bird) }
            spaces(gap, to: &grid)

            if row == 2 {
                write(info.title, tone: .prompt, to: &grid)
            } else if row == 3 {
                for _ in 0..<ruleWidth { grid.put(ConsoleBitmap.rule, tone: .rule) }
            } else if fields.indices.contains(row - firstField) {
                let (label, value) = fields[row - firstField]
                write(label, tone: .log, to: &grid)
                spaces(labelWidth - label.utf8.count, to: &grid)
                write(value, tone: .text, to: &grid)
            }

            grid.write(10, tone: .text)
        }
        grid.write(10, tone: .text)
    }

    private static func write(_ text: String, tone: TextGrid.Tone, to grid: inout TextGrid) {
        for byte in text.utf8 { grid.write(byte, tone: tone) }
    }

    private static func spaces(_ count: Int, to grid: inout TextGrid) {
        for _ in 0..<max(0, count) { grid.write(32, tone: .text) }
    }
}
