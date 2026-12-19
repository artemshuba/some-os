import SomeGraphics
import Testing

/// Picking must address the same physical pixel as the visible cursor tip.
struct PointerReviewTests {
    @Test func fractionalCursorAndHitUseTheSamePixelCenter() throws {
        var scene = LayerScene()
        let card = Layer(at: Point(0, 0), size: Size(8, 8), content: .back)
        try scene.commit(.init(.init(LayerID(.back, 0), card)), by: .back, replacingImage: true)
        var output = try LayerOutput(width: 800, height: 600, scale: 1.25)
        let image = [UInt8](repeating: 255, count: LayerOutput.imageBytes)
        var bytes = [UInt8](repeating: 0, count: 800 * 600 * 4)
        let cursor = Point(9.75, 4)
        let index = (4 * 800 + 9) * 4

        // Eight points occupy ten pixels. The tip is inside the last of those ten.
        var span = bytes.mutableSpan
        _ = try output.draw(scene, back: image.span, front: image.span, into: &span, cursor: cursor)
        let tip = span[index]
        let hit = output.hit(cursor)
        _ = try output.draw(scene, back: image.span, front: image.span, into: &span)
        let restored = span[index]

        #expect(tip == 8)
        #expect(restored == 255)
        #expect(hit == .back)
        #expect(output.logical(cursor) == output.logical(Point(9, 4)))
        #expect(output.hit(Point(10, 4)) == nil)
    }
}
