import SomeGraphics
import Testing

struct GraphicsContextTests {
    private let white = Paint.solid(Color(255, 255, 255))

    @Test func localScalePrecedesTheOuterTranslation() throws {
        let move = AffineTransform.translation(Vector(10, 5))
        let matrix = move.concatenating(.scale(2, 3))
        let point = matrix.apply(Point(1, 1))

        #expect(point == Point(12, 8))
        let recovered = try matrix.inverted().apply(point)
        #expect(recovered.x == 1)
        #expect(abs(recovered.y - 1) <= Float.ulpOfOne)
        #expect(try AffineTransform.rotation(sine: 1, cosine: 0).apply(Point(1, 0)) == Point(0, 1))
        #expect(throws: GraphicsError.invalidGeometry) { try AffineTransform.scale(0, 1).inverted() }
        #expect(throws: GraphicsError.invalidGeometry) { try AffineTransform.rotation(sine: 1, cosine: 1) }
    }

    @Test func touchingAndNegativeExtentsAreEmpty() {
        let a = Rect(-1, -1, 2, 2)

        #expect(a.contains(Point(-1, -1)))
        #expect(!a.contains(Point(1, 1)))
        #expect(a.intersection(Rect(1, -1, 3, 3)).isEmpty)
        #expect(Rect(0, 0, -1, 1).isEmpty)
        #expect(Rect(0, 0, 1, 0).isEmpty)
    }

    @Test func clipsStayFixedAndRestoreRecoversBothStateValues() throws {
        var g = GraphicsContext()
        g.clip(to: Rect(0, 0, 3, 1))
        g.save()
        g.clip(to: Rect(1, 0, 1, 1))
        g.concatenate(.translation(Vector(1, 0)))
        g.fill(Rect(0, 0, 3, 1), with: white)
        g.restore()
        g.fill(Rect(-1, 0, 2, 1), with: white)
        g.fill(Rect(3, 0, 1, 1), with: white)

        #expect(try alphas(g, width: 4) == [255, 255, 0, 0])
    }

    @Test func deviceScaleAppliesExactlyOnce() throws {
        for (scale, expected): (Float, [UInt8]) in [(1, [255, 0]), (1.5, [255, 128]), (2, [255, 255])] {
            var g = GraphicsContext(deviceScale: scale)
            g.fill(Rect(0, 0, 1, 1), with: white)

            #expect(try alphas(g) == expected)
        }
    }

    @Test func invalidInputPoisonsTheEntireListEvenOffscreen() throws {
        for value: Float in [.nan, .infinity, -.infinity, .greatestFiniteMagnitude] {
            var g = GraphicsContext()
            g.fill(Rect(0, 0, 1, 1), with: white)
            g.fill(Rect(value, 0, 1, 1), with: white)
            g.restore()

            #expect(throws: GraphicsError.invalidGeometry) { try g.finish() }
        }

        var rotated = GraphicsContext()
        rotated.concatenate(try .rotation(sine: 0.6, cosine: 0.8))
        rotated.clip(to: Rect(0, 0, 1, 1))
        #expect(rotated.error == .unsupportedClip)

        var singular = GraphicsContext()
        singular.concatenate(.scale(1, 0))
        #expect(singular.error == .invalidGeometry)

        var valid = GraphicsContext()
        valid.fill(Rect(-5, 0, 1, 1), with: white)
        valid.fill(Rect(0, 0, 0, 1), with: white)
        valid.fill(Rect(1, 0, 1, 1), with: white)
        #expect(try alphas(valid) == [0, 255])
    }

    @Test func stackRefusesOneSaveBeyondItsBudget() {
        var g = GraphicsContext()

        for _ in 0..<GraphicsContext.maximumDepth { g.save() }
        #expect(g.error == nil)
        g.save()
        #expect(g.error == .limitExceeded)
    }

    @Test func incompleteAndOversizedListsCannotBeReplayed() {
        var g = GraphicsContext()
        g.save()
        #expect(throws: GraphicsError.unbalancedState) { try g.finish() }
        g.restore()
        g.restore()
        #expect(g.error == .unbalancedState)

        var full = GraphicsContext()
        for _ in 0...GraphicsContext.maximumCommands {
            full.fill(Rect(0, 0, 1, 1), with: white)
        }
        #expect(full.error == .limitExceeded)
    }

    @Test func evenOddHoleAndCubicBoundariesAreSampledInDeviceSpace() throws {
        var p = Path()
        p.move(to: Point(0, 0))
        p.cubic(Point(1, 0), Point(2, 0), to: Point(3, 0))
        p.line(to: Point(3, 2))
        p.line(to: Point(0, 2))
        p.close()
        p.move(to: Point(1, 0))
        p.line(to: Point(2, 0))
        p.line(to: Point(2, 1))
        p.line(to: Point(1, 1))
        p.close()
        var g = GraphicsContext()
        g.fill(p, with: white)

        #expect(try alphas(g, width: 3) == [255, 0, 255])

        var curve = Path()
        curve.move(to: Point(0, 0))
        curve.cubic(Point(0, 1), Point(1, 1), to: Point(1, 0))
        curve.close()
        var curved = GraphicsContext()
        curved.fill(curve, with: white)
        #expect(try alphas(curved) == [159, 0])
    }

    @Test func pathsRequireClosureAndBoundedSubdivision() {
        var path = Path()
        path.move(to: Point(0, 0))
        var open = GraphicsContext()
        open.fill(path, with: white)
        #expect(open.error == .invalidPath)

        path.cubic(Point(0, 60000), Point(60000, 60000), to: Point(60000, 0))
        path.close()
        var huge = GraphicsContext()
        huge.fill(path, with: white)
        #expect(huge.error == .limitExceeded)
    }

    @Test func roundedCornersAndButtEndsStayInsideTheShape() throws {
        var g = GraphicsContext()
        g.fill(Rect(0, 0, 1, 1), radius: 99, with: white)
        g.line(from: Point(1, 0.5), to: Point(2, 0.5), width: 0.5, with: white)

        #expect(try alphas(g, width: 3) == [191, 128, 0])
    }

    private func alphas(_ context: GraphicsContext, width: Int = 2) throws -> [UInt8] {
        let target = RasterTarget(width: width, height: 1, rowBytes: width * 4, format: .premultipliedBGRA8)
        var renderer = SoftwareRenderer()
        var pixels = [UInt8](repeating: 0, count: width * 4)
        var span = pixels.mutableSpan
        try renderer.draw(context.finish(), target: target, into: &span)

        return (0..<width).map { pixels[$0 * 4 + 3] }
    }
}
