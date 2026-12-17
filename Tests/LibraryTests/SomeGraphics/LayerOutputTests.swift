import SomeGraphics
import Testing

struct LayerOutputTests {
    private let back = [UInt8](repeating: 255, count: LayerOutput.imageBytes)
    private let front = (0..<LayerOutput.imageBytes).map { UInt8($0 % 4 == 3 ? 255 : 0) }

    @Test func historiesFollowEachBufferAcrossSkippedCommits() throws {
        var scene = LayerScene()
        var a = try LayerOutput(width: 640, height: 480)
        var b = a
        var first = [UInt8](repeating: 17, count: 640 * 480 * 4)
        var second = first

        try scene.commit(Postcards.placement(.back), by: .back, replacingImage: true)
        #expect(try draw(scene, &a, &first) == 640 * 480)
        #expect(try draw(scene, &a, &first) == 0)
        try scene.commit(Postcards.placement(.front), by: .front, replacingImage: true)
        #expect(try draw(scene, &b, &second) == 640 * 480)
        try scene.commit(Postcards.placement(.front, moved: true), by: .front)

        let work = try draw(scene, &b, &second)
        #expect(work > 0 && work < 640 * 480)
        _ = try draw(scene, &a, &first)
        #expect(first == second)

        scene.disconnect(.front)
        _ = try draw(scene, &a, &first)
        var fresh = try LayerOutput(width: 640, height: 480)
        _ = try draw(scene, &fresh, &second)
        #expect(first == second)
    }

    @Test func pivotClipOpacityAndOrderHaveIndependentPixelChecks() throws {
        var scene = LayerScene()
        var output = try LayerOutput(width: 640, height: 480)
        var bytes = [UInt8](repeating: 0, count: 640 * 480 * 4)
        var parent = Layer(at: Point(100, 50), size: Size(4, 4))
        parent.pivot = Point(2, 2)
        parent.transform = AffineTransform(a: 0, b: 1, c: -1, d: 0)
        parent.clip = Rect(0, 0, 4, 1)
        parent.opacity = 128
        let id = LayerID(.back, 0)
        var child = Layer(at: Point(0, 0), size: parent.size, content: .back)
        child.parent = id
        try scene.commit(.init(.init(id, parent), .init(LayerID(.back, 1), child)), by: .back, replacingImage: true)
        _ = try draw(scene, &output, &bytes)
        let offset = 4 * (50 * 640 + 103)
        #expect(Array(bytes[(offset - 4)..<offset]) == [45, 32, 24, 0])
        #expect(Array(bytes[offset..<(offset + 4)]) == [150, 144, 140, 0])

        var cover = Layer(at: parent.position, size: parent.size, order: 1, content: .front)
        let top = LayerID(.front, 0)
        try scene.commit(.init(.init(top, cover)), by: .front, replacingImage: true)
        _ = try draw(scene, &output, &bytes)
        #expect(bytes[offset] == 0)

        cover.order = -1
        try scene.commit(.init(.init(top, cover)), by: .front)
        _ = try draw(scene, &output, &bytes)
        #expect(bytes[offset] == 128)
    }

    @Test func shortSourceDoesNotAdvanceHistory() throws {
        var output = try LayerOutput(width: 640, height: 480)
        var bytes = [UInt8](repeating: 17, count: 640 * 480 * 4)
        let scene = LayerScene()

        #expect(throws: GraphicsError.invalidLayout) {
            let empty: [UInt8] = []
            var span = bytes.mutableSpan
            _ = try output.draw(scene, back: empty.span, front: front.span, into: &span)
        }
        #expect(bytes.allSatisfy { $0 == 17 })
        #expect(try draw(scene, &output, &bytes) == 640 * 480)
    }

    private func draw(_ scene: LayerScene, _ output: inout LayerOutput, _ bytes: inout [UInt8]) throws -> Int {
        var span = bytes.mutableSpan
        return try output.draw(scene, back: back.span, front: front.span, into: &span).cleared
    }
}
