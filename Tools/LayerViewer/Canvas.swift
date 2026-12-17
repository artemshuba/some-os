import Foundation
import SomeGraphics

/// A software buffer and two retained source images shared by the viewer and the headless comparison.
final class Canvas {
    private(set) var pixels: [UInt8]
    private let back: [UInt8]
    private let front: [UInt8]
    private var scene = LayerScene()
    private var output: LayerOutput
    private var moved = false
    private var width: Int
    private var height: Int
    private var scale: Float

    init(width: Int, height: Int, scale: Float) throws {
        self.width = width
        self.height = height
        self.scale = scale
        output = try LayerOutput(width: width, height: height, scale: scale)
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        back = try Self.image(.back)
        front = try Self.image(.front)
    }

    /// Compare each frame before Core Graphics gets a chance to interpret any bytes.
    static func verify(at directory: URL) throws {
        let canvas = try Canvas(width: 640, height: 480, scale: 1)
        var lines = ""

        for frame in 1...6 {
            let work = try canvas.advance(to: frame)
            var clean = try LayerOutput(width: 640, height: 480)
            var reference = [UInt8](repeating: 0, count: canvas.pixels.count)
            let base = canvas.back
            let top = canvas.front
            var span = reference.mutableSpan
            _ = try clean.draw(canvas.scene, back: base.span, front: top.span, into: &span)
            guard canvas.pixels == reference else { throw GraphicsError.invalidGeometry }

            let digest = Postcards.checksum(reference.span)
            lines += "\(frame) \(work.cleared) \(work.sampled) \(digest)\n"
            if frame == 4 {
                try Data(reference).write(to: directory.appendingPathComponent("moved.bgrx"))
            }
        }

        // Exercise the same click and backing changes as the window, without a display server.
        let window = try Canvas(width: 640, height: 480, scale: 1)
        try window.open()
        let initial = window.pixels
        try window.moveFront(true)
        guard window.pixels != initial else { throw GraphicsError.invalidGeometry }
        try window.resize(width: 1440, height: 1080, scale: 2)
        guard window.pixels.count == 1440 * 1080 * 4 else { throw GraphicsError.invalidLayout }
        try window.moveFront(false)
        try window.resize(width: 640, height: 480, scale: 1)
        guard window.pixels == initial else { throw GraphicsError.invalidGeometry }

        try lines.write(to: directory.appendingPathComponent("frames.txt"), atomically: true, encoding: .utf8)
    }

    /// Open with both cards in place.
    func open() throws {
        try scene.commit(Postcards.placement(.back), by: .back, replacingImage: true)
        try scene.commit(Postcards.placement(.front), by: .front, replacingImage: true)
        _ = try render()
    }

    /// Start, display reset, overlap, transform, disconnect and survivor.
    private func advance(to step: Int) throws -> LayerOutput.Work {
        switch step {
        case 1:
            try scene.commit(Postcards.placement(.back), by: .back, replacingImage: true)
        case 2:
            output = try LayerOutput(width: width, height: height, scale: scale)
        case 3:
            try scene.commit(Postcards.placement(.front), by: .front, replacingImage: true)
        case 4:
            try scene.commit(Postcards.placement(.front, moved: true), by: .front)
        case 5:
            scene.disconnect(.front)
        default:
            try scene.commit(Postcards.placement(.back, moved: true), by: .back)
        }

        return try render()
    }

    /// A click switches between the two placements.
    func moveFront(_ moved: Bool) throws {
        if self.moved == moved { return }
        try scene.commit(Postcards.placement(.front, moved: moved), by: .front)
        self.moved = moved
        _ = try render()
    }

    /// Resize or change scale without redrawing the sources.
    func resize(width: Int, height: Int, scale: Float) throws {
        if self.width == width && self.height == height && self.scale == scale { return }
        output = try LayerOutput(width: width, height: height, scale: scale)
        self.width = width
        self.height = height
        self.scale = scale
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        _ = try render()
    }

    private static func image(_ owner: LayerID.Owner) throws -> [UInt8] {
        let target = RasterTarget(
            width: LayerOutput.imageWidth, height: LayerOutput.imageHeight,
            rowBytes: LayerOutput.imageWidth * 4, format: .premultipliedBGRA8)
        var renderer = SoftwareRenderer()
        var bytes = [UInt8](repeating: 0, count: LayerOutput.imageBytes)
        var span = bytes.mutableSpan
        try renderer.draw(Postcards.drawing(owner), target: target, into: &span)
        return bytes
    }

    private func render() throws -> LayerOutput.Work {
        let base = back
        let top = front
        var span = pixels.mutableSpan
        return try output.draw(scene, back: base.span, front: top.span, into: &span)
    }
}
