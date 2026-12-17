import SomeGraphics
import Testing

struct SoftwareRendererTests {
    @Test func alternatingScenesLeaveNoStaleCoverageOrWorkspaceGrowth() throws {
        let target = RasterTarget(width: 513, height: 1, rowBytes: 2052, format: .bgrx8)
        let black = Paint.solid(Color(0, 0, 0))
        var blank = GraphicsContext()
        blank.fill(Rect(0, 0, 513, 1), with: black)
        let empty = try blank.finish()
        var stripe = GraphicsContext()
        stripe.fill(Rect(0, 0, 513, 1), with: black)
        stripe.line(from: Point(0, 0.5), to: Point(513, 0.5), width: 1, with: .solid(Color(0, 255, 0)))
        let filled = try stripe.finish()
        var renderer = SoftwareRenderer()
        var pixels = [UInt8](repeating: 0, count: target.rowBytes)
        var span = pixels.mutableSpan
        try renderer.draw(filled, target: target, into: &span)
        let warm = renderer.workspaceBytes

        for i in 0..<100 {
            let isEmpty = i.isMultiple(of: 2)
            try renderer.draw(isEmpty ? empty : filled, target: target, into: &span)

            #expect(span[1] == (isEmpty ? 0 : 255))
            #expect(span[1025] == (isEmpty ? 0 : 255))
            #expect(span[2049] == (isEmpty ? 0 : 255))
            #expect(renderer.workspaceBytes == warm)
        }
    }
}
