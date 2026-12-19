import SomeGraphics
import Testing

struct PointerTests {
    @Test func reportBoundariesPreserveEdges() {
        var decoder = PointerDecoder(.relative)
        var samples: [PointerSample] = []
        let events = [
            (2, 0, 20), (1, 272, 1), (2, 0, -30), (1, 273, 1),
            (2, 1, 15), (1, 272, 0), (2, 8, -1), (1, 273, 0),
        ]
        for (type, code, value) in events {
            #expect(decoder.receive(UInt16(type), UInt16(code), Int32(value), into: &samples))
        }
        #expect(samples.isEmpty)
        #expect(decoder.receive(0, 0, 0, into: &samples))
        #expect(samples.map(\.buttons) == [1, 3, 2, 0])
        #expect(samples.map(\.changed) == [1, 2, 1, 2])
        #expect(samples.map(\.wheel) == [-1, 0, 0, 0])
        #expect(samples.allSatisfy { $0.pixel == Point(310, 255) && !$0.motionOnly })
    }

    @Test func droppedReportsCancelPartialState() {
        var decoder = PointerDecoder(.relative)
        var samples: [PointerSample] = []
        #expect(decoder.receive(1, 272, 1, into: &samples))
        #expect(decoder.receive(0, 3, 0, into: &samples))
        #expect(!decoder.receive(0, 0, 0, into: &samples))
        #expect(samples.isEmpty)
        #expect(decoder.receive(2, 0, .min, into: &samples))
        #expect(decoder.receive(2, 1, .max, into: &samples))
        #expect(decoder.receive(0, 0, 0, into: &samples))
        #expect(samples.first?.pixel == Point(0, 479))
        #expect(samples.first?.buttons == 0)
        for i in 0...32 { _ = decoder.receive(1, 272, Int32(1 - i % 2), into: &samples) }
        #expect(!decoder.receive(0, 0, 0, into: &samples))
        #expect(samples.count == 1)
    }

    @Test func tabletEndpointsAreInclusive() {
        var decoder = PointerDecoder(.absolute(.min, .max, -900, 1024))
        var samples: [PointerSample] = []
        for value in [Int32.min, Int32.max] {
            _ = decoder.receive(3, 0, value, into: &samples)
            _ = decoder.receive(3, 1, value, into: &samples)
            _ = decoder.receive(0, 0, 0, into: &samples)
        }
        #expect(samples.map(\.pixel) == [Point(0, 0), Point(639, 479)])
    }

    @Test func onlyFencedGeometryAcceptsHits() throws {
        var scene = LayerScene()
        var output = try LayerOutput(width: 802, height: 602, scale: 1.25)
        var bytes = [UInt8](repeating: 0, count: 802 * 602 * 4)
        let image = [UInt8](repeating: 255, count: LayerOutput.imageBytes)
        try scene.commit(Postcards.placement(.back), by: .back, replacingImage: true)
        var parent = Layer(at: Point(100, 100), size: Size(100, 100), order: 2)
        parent.transform = AffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 100)
        parent.clip = Rect(0, 0, 50, 100)
        var child = Layer(at: Point(0, 0), size: parent.size, content: .front)
        child.parent = LayerID(.front, 0)
        child.clip = Rect(0, 0, 100, 50)
        let first = LayerTransaction(.init(LayerID(.front, 0), parent), .init(LayerID(.front, 1), child))
        try scene.commit(first, by: .front, replacingImage: true)
        let hit = Point(220, 157)
        #expect(output.hit(hit) == nil)
        var span = bytes.mutableSpan
        _ = try output.draw(scene, back: image.span, front: image.span, into: &span, cursor: hit)
        #expect(output.hit(hit) == .front)
        #expect(output.hit(Point(157, 157)) == .back)
        #expect(output.hit(Point(220, 220)) == .back)
        parent.position = Point(210, 100)
        try scene.commit(.init(.init(LayerID(.front, 0), parent)), by: .front)
        #expect(output.hit(hit) == .front)
        _ = try output.draw(scene, back: image.span, front: image.span, into: &span)
        #expect(output.hit(hit) == .back)
        #expect(span[(157 * 802 + 220) * 4] == 255)
    }

    @Test func clickDuringMotionUsesTheLastDrawnPosition() throws {
        let id = LayerID(.front, 0)
        var scene = LayerScene()
        var motion = LayerMotion()
        var output = try LayerOutput(width: 640, height: 480)
        let image = [UInt8](repeating: 255, count: LayerOutput.imageBytes)
        var bytes = [UInt8](repeating: 0, count: 640 * 480 * 4)
        var span = bytes.mutableSpan
        try scene.commit(Postcards.placement(.front), by: .front, replacingImage: true)
        try motion.move(id, by: .front, to: Point(140, 0), at: 1, in: scene)
        try motion.advance(at: 1.05, in: &scene)
        _ = try output.draw(scene, back: image.span, front: image.span, into: &span)
        let offset = try #require(output.translation(id))
        #expect(offset.x > 0 && offset.x < 140)
        try motion.advance(at: 5, in: &scene)
        let pixel = Point(174 + offset.x.rounded(.down), 266)
        var decoder = PointerDecoder(.relative)
        var samples: [PointerSample] = []
        _ = decoder.receive(1, 272, 1, into: &samples)
        _ = decoder.receive(0, 0, 0, into: &samples)
        var router = PointerRouter()
        let down = try #require(samples.first)
        #expect(router.route(down, hit: output.hit(pixel)) == .front)
        #expect(output.translation(id) == offset)
        _ = try output.draw(scene, back: image.span, front: image.span, into: &span)
        #expect(output.hit(pixel) == nil)
        #expect(router.capture == .front)
    }

    @Test func captureSurvivesLeaveAndEndsOnLoss() throws {
        var router = PointerRouter()
        var decoder = PointerDecoder(.relative)
        func sample(_ type: UInt16, _ code: UInt16, _ value: Int32) throws -> PointerSample {
            var samples: [PointerSample] = []
            _ = decoder.receive(type, code, value, into: &samples)
            _ = decoder.receive(0, 0, 0, into: &samples)
            return try #require(samples.first)
        }
        let down = try sample(1, 272, 1)
        let move = try sample(2, 0, 25)
        let up = try sample(1, 272, 0)
        let hover = try sample(2, 0, -25)
        #expect(router.route(down, hit: .back) == .back)
        #expect(router.route(move, hit: nil) == .back)
        #expect(router.route(up, hit: .front) == .back)
        #expect(router.route(hover, hit: .front) == .front)
        #expect(router.focus == .back)
        #expect(router.route(down, hit: .front) == .front)
        #expect(router.reset() == .front)
        #expect(router.capture == nil)
        #expect(router.route(down, hit: .back) == .back)
        router.disconnect(.back)
        #expect(router.route(move, hit: .front) == nil)
        #expect(router.route(up, hit: .front) == nil)
        #expect(router.focus == .front)
        #expect(router.route(down, hit: .front) == .front)
    }
}
