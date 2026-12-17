import SomeGraphics
import Testing

struct ReflectedCoverageTests {
    private let white = Paint.solid(Color(255, 255, 255))

    @Test func aReflectedMaskIncludesItsLocalOriginUnlessTheDeviceClipExcludesIt() throws {
        let samples: [UInt8] = [255]

        for clipped in [false, true] {
            var g = GraphicsContext()

            if clipped {
                g.clip(to: Rect(0, 0, 1.5, 1))
            }

            // Device centers 0.5 and 1.5 map to local x = 1 (excluded) and x = 0 (included).
            g.concatenate(AffineTransform(a: -1, tx: 1.5))
            g.mask(samples.span, width: 1, height: 1, rowBytes: 1, at: Point(0, 0), with: white)
            let alpha = try draw(g)

            #expect(alpha == (clipped ? [0, 0] : [0, 255]))
        }
    }

    @Test func reflectingAThinRoundedStripPreservesOneOfFourSampleColumns() throws {
        var g = GraphicsContext()
        g.concatenate(AffineTransform(a: -1, tx: 0.375))
        g.fill(Rect(0, -1, 0.25, 3), radius: 0.125, with: white)

        // The entire visible row is between the rounded ends. Four of sixteen samples lie inside.
        #expect(try draw(g) == [64, 0])
    }

    private func draw(_ context: GraphicsContext) throws -> [UInt8] {
        let target = RasterTarget(width: 2, height: 1, rowBytes: 8, format: .premultipliedBGRA8)
        var renderer = SoftwareRenderer()
        var pixels = [UInt8](repeating: 0, count: 8)
        var span = pixels.mutableSpan
        try renderer.draw(context.finish(), target: target, into: &span)

        return [pixels[3], pixels[7]]
    }
}
