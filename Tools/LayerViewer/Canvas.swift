import Foundation
import SomeGraphics

/// A software buffer and two retained source images shared by the viewer and the headless comparison.
final class Canvas {
    private(set) var pixels: [UInt8]
    private let back: [UInt8]
    private let front: [UInt8]
    private var scene = LayerScene()
    private var output: LayerOutput
    private var tracks = LayerMotion(bounds: Rect(-148, -128, 292, 204))
    private let frontID = LayerID(.front, 0)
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
        try window.move(to: true, at: 1, reduced: false)
        _ = try window.sample(at: 1.15)
        guard window.pixels != initial else { throw GraphicsError.invalidGeometry }
        try window.resize(width: 1440, height: 1080, scale: 2)
        guard window.pixels.count == 1440 * 1080 * 4 else { throw GraphicsError.invalidLayout }
        try window.move(to: false, at: 1.16, reduced: true)
        _ = try window.sample(at: 1.16)
        try window.resize(width: 640, height: 480, scale: 1)
        guard window.pixels == initial else { throw GraphicsError.invalidGeometry }

        // Release a fast drag against the right edge. The spring must respect the same limits.
        try window.drag(to: Point(20, 0), at: 2)
        try window.drag(to: Point(144, 0), at: 2.01)
        try window.move(to: true, at: 2.02, reduced: false)
        _ = try window.sample(at: 2.03)
        guard window.offset.x <= 144 else {
            print("Release outside canvas at x = \(window.offset.x)")
            throw GraphicsError.invalidGeometry
        }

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

    /// The displayed translation at capture, before any subsequent drag event.
    var offset: Point {
        guard let matrix = try? scene.placement(frontID, by: .front).transform else { return Point(0, 0) }
        return Point(matrix.tx, matrix.ty)
    }

    /// Retarget a click or release from a drag, using the same two endpoints as the guest.
    func move(to moved: Bool, at time: Double, reduced: Bool) throws {
        let target = moved ? Point(92, 38) : Point(0, 0)
        try tracks.move(frontID, by: .front, to: target, at: time, in: scene, reduced: reduced)
    }

    /// Capture is direct and bounded by the visible postcard area.
    func drag(to point: Point, at time: Double) throws {
        try tracks.drag(frontID, by: .front, to: point, at: time, in: &scene)
        _ = try render()
    }

    /// Returns whether another display callback is needed.
    func sample(at time: Double) throws -> Bool {
        guard tracks.active else { return false }
        try tracks.advance(at: time, in: &scene)
        _ = try render()
        return tracks.active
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
