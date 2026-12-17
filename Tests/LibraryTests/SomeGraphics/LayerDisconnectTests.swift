import SomeGraphics
import Testing

/// Removing earlier roots must preserve parent links in the surviving flattened subtree.
struct LayerDisconnectTests {
    @Test func removingTheBackClientKeepsTheFrontClip() throws {
        var scene = LayerScene()
        try scene.commit(Postcards.placement(.back), by: .back, replacingImage: true)
        try scene.commit(Postcards.placement(.front), by: .front, replacingImage: true)

        // After compaction the old parent index names this unrelated group. Its empty clip
        // must never hide the front postcard.
        var group = Layer(at: Point(0, 0), size: Size(1, 1), order: 2)
        group.clip = Rect(0, 0, 0, 0)
        try scene.commit(.init(.init(LayerID(.front, 2), group)), by: .front)
        scene.disconnect(.back)

        var output = try LayerOutput(width: 640, height: 480)
        let white = [UInt8](repeating: 255, count: LayerOutput.imageBytes)
        var pixels = [UInt8](repeating: 0, count: 640 * 480 * 4)
        var span = pixels.mutableSpan
        let work = try output.draw(scene, back: white.span, front: white.span, into: &span)
        #expect(work.sampled > 0)
        #expect(pixels[4 * (266 * 640 + 324)] > 200)
    }
}
