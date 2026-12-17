import SomeGraphics
import Testing

struct RasterTargetTests {
    private let red = Paint.solid(Color(255, 0, 0, 128))
    private let blue = Paint.solid(Color(0, 0, 255))

    @Test func halfRedOverBluePreservesDisplayChannelOrder() throws {
        var g = GraphicsContext()
        g.fill(Rect(0, 0, 1, 1), with: red)
        let list = try g.finish()

        #expect(try render(list, [255, 0, 0, 99], format: .bgrx8) == [127, 0, 128, 0])
        #expect(try render(list, [0, 0, 0, 0]) == [0, 0, 128, 128])
    }

    @Test func compositingUsesCoverageOnceAndRespectsOrder() throws {
        var g = GraphicsContext()
        g.fill(Rect(0, 0, 1, 1), with: red)
        g.fill(Rect(0, 0, 1, 1), with: blue)
        g.fill(Rect(0, 0, 1, 1), with: .solid(Color(255, 255, 255, 0)))
        g.fill(Rect(1, 0, 0.5, 1), with: red)

        #expect(try render(g.finish(), Array(repeating: 0, count: 8)) == [255, 0, 0, 255, 0, 0, 64, 64])
    }

    @Test func shortPitchIsRejectedBeforeAnyWrite() throws {
        // Both rows have enough backing bytes even if a broken validator allows overlap.
        let target = RasterTarget(width: 3, height: 2, rowBytes: 11, format: .bgrx8)
        try expectRefusal(target, count: 32)
    }

    @Test func impossibleLayoutsAndOneMissingByteLeaveEverySentinelIntact() throws {
        let invalid = [
            (0, 1, 4), (1, -1, 4), (1, 2, -1), (Int.max, 1, 4),
            (1, Int.max, Int.max), (3, 2, 16),
        ]

        for (width, height, pitch) in invalid {
            let target = RasterTarget(width: width, height: height, rowBytes: pitch, format: .bgrx8)
            try expectRefusal(target, count: 27)
        }
    }

    @Test func replayIntoOddRowsPreservesEveryGuardAndTheFinalPartialRow() throws {
        var g = GraphicsContext()
        g.fill(Rect(0, 0, 3, 2), with: blue)
        let list = try g.finish()

        for pitch in [12, 17] {
            var bytes = [UInt8](repeating: 77, count: 1 + pitch + 12 + 1)
            let target = RasterTarget(width: 3, height: 2, rowBytes: pitch, format: .bgrx8)
            var renderer = SoftwareRenderer()
            var all = bytes.mutableSpan
            var span = all._mutatingExtracting(1..<(1 + pitch + 12))
            try renderer.draw(list, target: target, into: &span)

            let row: [UInt8] = [255, 0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0]
            let expected = [77] + row + [UInt8](repeating: 77, count: pitch - 12) + row + [77]
            #expect(bytes == expected)
        }
    }

    @Test func gradientsClampAndInterpolatePremultipliedStops() throws {
        let start = Color(255, 0, 0, 0)
        let end = Color(0, 0, 255)
        let axis = Paint.linear(Point(1.5, 0), Point(3.5, 0), start, end)
        let radial = Paint.radial(Point(1.5, 0.5), 2, start, end)

        for paint in [axis, radial] {
            var g = GraphicsContext()
            g.fill(Rect(0, 0, 5, 1), with: paint)
            let bytes = try render(g.finish(), Array(repeating: 0, count: 20))

            #expect(Array(bytes[4..<12]) == [0, 0, 0, 0, 128, 0, 0, 128])
            #expect(Array(bytes[12..<20]) == [255, 0, 0, 255, 255, 0, 0, 255])
        }

        for paint in [Paint.radial(Point(0, 0), 0, start, end), .linear(Point(1, 1), Point(1, 1), start, end)] {
            var g = GraphicsContext()
            g.fill(Rect(0, 0, 0.5, 1), with: paint)
            #expect(try render(g.finish(), [0, 0, 0, 0]) == [128, 0, 0, 128])
        }
    }

    @Test func masksCopyTheirSamplesAndRespectPitchClipAndOrigin() throws {
        var samples: [UInt8] = [255, 0, 33, 128, 255]
        var g = GraphicsContext()
        g.clip(to: Rect(0, 0, 1, 1))
        g.mask(samples.span, width: 2, height: 2, rowBytes: 3, at: Point(0, -1), with: blue)
        samples[3] = 0

        #expect(try render(g.finish(), Array(repeating: 0, count: 8)) == [128, 0, 0, 128, 0, 0, 0, 0])

        var invalid = GraphicsContext()
        invalid.mask(samples.span, width: 2, height: 2, rowBytes: 4, at: Point(0, 0), with: blue)
        #expect(invalid.error == .invalidLayout)

        let large = [UInt8](repeating: 0, count: GraphicsContext.maximumMaskBytes + 1)
        var full = GraphicsContext()
        full.mask(large.span, width: 1, height: large.count, rowBytes: 1, at: Point(0, 0), with: blue)
        #expect(full.error == .limitExceeded)
    }

    private func render(
        _ list: DrawList, _ initial: [UInt8], format: RasterTarget.Format = .premultipliedBGRA8
    ) throws -> [UInt8] {
        let target = RasterTarget(width: initial.count / 4, height: 1, rowBytes: initial.count, format: format)
        var renderer = SoftwareRenderer()
        var bytes = initial
        var span = bytes.mutableSpan
        try renderer.draw(list, target: target, into: &span)

        return bytes
    }

    private func expectRefusal(_ target: RasterTarget, count: Int) throws {
        var g = GraphicsContext()
        g.fill(Rect(0, 0, 3, 2), with: blue)
        let list = try g.finish()
        let sentinel = [UInt8](repeating: 77, count: count)
        var bytes = sentinel
        var renderer = SoftwareRenderer()

        #expect(throws: GraphicsError.invalidLayout) {
            var span = bytes.mutableSpan
            try renderer.draw(list, target: target, into: &span)
        }
        #expect(bytes == sentinel)
    }
}
