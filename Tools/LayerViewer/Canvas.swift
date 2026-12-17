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
    private var frameTime: Double?
    private var springStart: Double = 0
    private var eventTime: Double = 0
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

        try window.verifyInterruptions(initial: initial)
        try lines.write(to: directory.appendingPathComponent("frames.txt"), atomically: true, encoding: .utf8)
    }

    /// Click, drag back, release, then click before AppKit draws another frame.
    private func verifyInterruptions(initial: [UInt8]) throws {
        try move(to: true, at: 3, reduced: false)
        _ = try sample(at: 4)
        try drag(to: offset, at: 4.1)
        try drag(to: Point(32, 12), at: 4.2)
        try move(to: false, at: 4.21, reduced: false)
        _ = try sample(at: 4.21)
        let released = offset
        let visible = pixels
        try move(to: true, at: 4.31, reduced: false)
        _ = try sample(at: 4.31)
        guard offset == released, pixels == visible else {
            print("Click jumped from \(released) to \(offset)")
            throw GraphicsError.invalidGeometry
        }

        // A second interruption must also preserve the last drawn state and its velocity.
        _ = try sample(at: 4.32)
        let interrupted = offset
        guard interrupted.x < released.x else { throw GraphicsError.invalidGeometry }
        try move(to: false, at: 4.42, reduced: false)
        _ = try sample(at: 4.42)
        guard offset == interrupted else { throw GraphicsError.invalidGeometry }
        _ = try sample(at: 6)
        guard pixels == initial else { throw GraphicsError.invalidGeometry }

        // Two releases can arrive before AppKit draws even the first frame.
        try drag(to: offset, at: 7)
        try drag(to: Point(60, 10), at: 7.1)
        let pending = pixels
        try move(to: true, at: 7.11, reduced: false)
        try move(to: false, at: 7.23, reduced: false)
        _ = try sample(elapsed: 0)
        guard pixels == pending else { throw GraphicsError.invalidGeometry }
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
        // A click interrupts the frame the view drew. Advancing the old spring through an
        // unpainted interval would start the new motion at a position the user never saw.
        let start = frameTime ?? time
        try tracks.move(frontID, by: .front, to: target, at: start, in: scene, reduced: reduced)
        frameTime = start
        springStart = start
        eventTime = time
    }

    /// Capture is direct and bounded by the visible postcard area.
    func drag(to point: Point, at time: Double) throws {
        if tracks.active { tracks.cancel(.front) }
        try tracks.drag(frontID, by: .front, to: point, at: time, in: &scene)
        frameTime = nil
        _ = try render()
    }

    /// Returns whether another display callback is needed.
    func sample(at time: Double) throws -> Bool {
        try sample(elapsed: time - eventTime)
    }

    /// The window starts playback on its first draw after release, using a monotonic elapsed time.
    func sample(elapsed: Double) throws -> Bool {
        guard tracks.active else { return false }
        let time = springStart + elapsed
        try tracks.advance(at: time, in: &scene)
        _ = try render()
        frameTime = tracks.active ? time : nil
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
