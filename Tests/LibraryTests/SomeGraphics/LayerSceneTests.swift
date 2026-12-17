import SomeGraphics
import Testing

struct LayerSceneTests {
    private let root = LayerID(.back, 0)
    private let child = LayerID(.back, 1)
    private let group = Layer(at: Point(0, 0), size: Size(320, 240))

    @Test func grantChecksPrecedePublication() throws {
        var scene = LayerScene()
        var layer = group
        layer.content = .front
        #expect(throws: LayerScene.Refusal.foreign) {
            try scene.commit(.init(.init(root, layer)), by: .back, replacingImage: true)
        }

        layer.content = .back
        #expect(throws: LayerScene.Refusal.missingContent) {
            try scene.commit(.init(.init(root, layer)), by: .back)
        }
        #expect(throws: LayerScene.Refusal.foreign) {
            try scene.commit(.init(.init(root, group)), by: .front)
        }

        layer.parent = LayerID(.front, 1)
        #expect(throws: LayerScene.Refusal.foreign) {
            try scene.commit(.init(.init(root, layer)), by: .back, replacingImage: true)
        }
    }

    @Test func graphValidationIsAtomic() throws {
        var scene = LayerScene()
        var layer = group
        layer.parent = root
        try scene.commit(.init(.init(child, layer), .init(root, group)), by: .back)

        layer.parent = child
        #expect(throws: LayerScene.Refusal.cycle) {
            try scene.commit(.init(.init(root, layer)), by: .back)
        }
        #expect(throws: LayerScene.Refusal.stale) {
            try scene.commit(.init(.init(root, nil)), by: .back)
        }
        #expect(throws: LayerScene.Refusal.duplicate) {
            try scene.commit(.init(.init(child, nil), .init(child, group)), by: .back)
        }

        try scene.commit(.init(.init(root, nil), .init(child, nil)), by: .back)
        #expect(throws: LayerScene.Refusal.stale) {
            try scene.commit(.init(.init(root, group)), by: .back)
        }
        try scene.commit(.init(.init(LayerID(.back, 0, generation: 2), group)), by: .back)
    }

    @Test func theGraphAndGeometryStayBounded() throws {
        var scene = LayerScene()

        for i in 0..<LayerScene.maximumDepth {
            var layer = group
            if i > 0 { layer.parent = LayerID(.back, i - 1) }
            try scene.commit(.init(.init(LayerID(.back, i), layer)), by: .back)
        }

        var layer = group
        layer.parent = LayerID(.back, LayerScene.maximumDepth - 1)
        #expect(throws: LayerScene.Refusal.limit) {
            try scene.commit(.init(.init(LayerID(.back, LayerScene.maximumDepth), layer)), by: .back)
        }
        for i in [Int.min, LayerScene.capacity, Int.max] {
            #expect(throws: LayerScene.Refusal.limit) {
                try scene.commit(.init(.init(LayerID(.back, i), group)), by: .back)
            }
        }

        for matrix in [AffineTransform(a: 0), AffineTransform(ty: .infinity), AffineTransform(b: .nan)] {
            layer = group
            layer.transform = matrix
            #expect(throws: LayerScene.Refusal.geometry) {
                try scene.commit(.init(.init(root, layer)), by: .back)
            }
        }
    }
}
