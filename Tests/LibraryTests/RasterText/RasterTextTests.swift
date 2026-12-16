import Testing

@testable import RasterText

/// Cell editing, font selection and the actual byte order consumed by the device.
struct RasterTextTests {
    @Test func boundsAreCheckedBeforeMultiplication() throws {
        #expect(Viewport(width: Int.max, height: 900) == nil)
        #expect(Viewport(width: 640, height: 479) == nil)
        #expect(Viewport(width: 639, height: 480) == nil)
        #expect(Viewport(width: 3840, height: 2161) == nil)

        for (width, height, size) in [
            (640, 480, 16), (1280, 720, 20), (1441, 901, 24), (1920, 1080, 32), (3840, 2160, 64),
        ] {
            let view = try #require(Viewport(width: width, height: height))
            #expect(view.cellHeight == size)
            #expect(view.columns >= 80 && view.rows >= 30)
            #expect(view.left >= 0 && view.top >= 0)
            #expect(view.left + view.columns * view.cellWidth <= width)
            #expect(view.top + view.rows * view.cellHeight <= height)
        }
    }

    @Test func delayedWrapAndSerialEraseCrossTheRightEdge() {
        var grid = TextGrid(columns: 3, rows: 2)
        for byte in "abcx\u{8} \u{8}\u{8} \u{8}d\n".utf8 {
            grid.write(byte, tone: .text)
        }
        #expect(grid[2, 0].byte == 100)
        #expect(grid.row == 1 && grid.column == 0)
        for byte in "1234567".utf8 {
            grid.write(byte, tone: .prompt)
        }
        #expect(grid[0, 0].byte == 52)
        #expect(grid[0, 1].byte == 55)
        #expect(grid[1, 1].byte == 32)
    }

    @Test func cursorIsReversibleAndTheRasterLeavesPagePaddingAlone() throws {
        let view = try #require(Viewport(width: 640, height: 480))
        var rows = [UInt16](repeating: 0, count: 16 * RasterFont.glyphCount)
        rows[(65 - 32) * 16] = 0x8000
        var raster = TextRaster(view: view, font: RasterFont(height: 16, rows: rows))
        var grid = TextGrid(columns: view.columns, rows: view.rows)
        grid.write(65, tone: .prompt)
        var buffer = [UInt8](repeating: 123, count: 640 * 480 * 4 + 1)
        for cursor in [true, false] {
            var bytes = buffer.mutableSpan
            raster.draw(grid, cursor: cursor, into: &bytes)
            #expect(Array(buffer.prefix(4)) == [0x4E, 0x82, 0xFF, 0])
            #expect(buffer[(15 * 640 + 8) * 4] == (cursor ? 0x4E : 0x19))
            #expect(buffer.last == 123)
        }
    }
}

extension RasterTextTests {
    @Test func internalGlyphsScrollWithTheirColorButCannotBeTyped() {
        var grid = TextGrid(columns: 3, rows: 2)
        grid.write(10, tone: .text)
        grid.write(142, tone: .text)
        #expect(grid.column == 0)
        grid.put(141, tone: .bird)
        grid.put(142, tone: .rule)
        grid.write(10, tone: .text)
        #expect(grid[0, 0].byte == 141 && grid[0, 0].tone == .bird)
        #expect(grid[1, 0].byte == 142 && grid[1, 0].tone == .rule)
        #expect(grid[0, 1].byte == 32)
    }

    @Test func translucentInkBlendsEachChannelOnce() throws {
        let view = try #require(Viewport(width: 640, height: 480))
        let masks = [UInt8](repeating: 128, count: 8 * 16 * RasterFont.glyphCount)
        var raster = TextRaster(view: view, font: RasterFont(width: 8, height: 16, coverage: masks))
        var grid = TextGrid(columns: view.columns, rows: view.rows)
        grid.write(65, tone: .text)
        var buffer = [UInt8](repeating: 0, count: 640 * 480 * 4)
        var bytes = buffer.mutableSpan
        raster.draw(grid, cursor: false, into: &bytes)
        #expect(Array(buffer.prefix(4)) == [83, 106, 138, 0])
    }
}
