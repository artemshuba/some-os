import SomeGraphics

/// A printable sample sheet in a 640 by 480 logical viewport.
struct Specimen {
    private let paper = Color(245, 244, 239)
    private let ink = Color(26, 38, 53)
    private let blue = Color(53, 87, 203)
    private let teal = Color(0, 130, 123)
    private let orange = Color(235, 87, 54)

    private let small = ConsoleBitmap.rows(height: 16)
    private let large = ConsoleBitmap.rows(height: 32)

    /// Before presentation, check both marker centers in the first frame's BGRX memory.
    static func hasFirstMarker(_ bytes: Span<UInt8>) -> Bool {
        let first = (36 * 640 + 580) * 4
        let last = (36 * 640 + 600) * 4

        return bytes.count > last + 2 && bytes[first] == 123 && bytes[first + 1] == 130 && bytes[first + 2] == 0
            && bytes[last] == 239 && bytes[last + 1] == 244 && bytes[last + 2] == 245
    }

    /// Records a fresh frame, covering the previous marker with opaque paper.
    func drawing(frame: Int) throws(GraphicsError) -> DrawList {
        var g = GraphicsContext()
        g.fill(Rect(0, 0, 640, 480), with: .solid(paper))
        text("someOS", 32, 20, ink, &g, large: true)
        text("SOFTWARE RASTER", 152, 28, blue, &g)
        text("640 x 480", 488, 28, ink, &g)
        g.circle(at: Point(frame == 1 ? 580 : 600, 36), radius: 7, with: .solid(teal))

        for y in [68, 196, 336] {
            g.fill(Rect(32, Float(y), 576, 1), with: .solid(Color(202, 205, 205)))
        }

        forms(&g)
        gradients(&g)
        layers(&g)
        silhouette(&g)
        try transforms(&g)
        masks(&g)
        return try g.finish()
    }

    private func forms(_ g: inout GraphicsContext) {
        text("01  FORM", 32, 84, ink, &g)
        g.fill(Rect(32, 120, 44, 48), with: .solid(ink))
        g.fill(Rect(88, 120, 44, 48), radius: 8, with: .solid(blue))
        g.fill(Rect(144, 120, 44, 48), radius: 18, with: .solid(teal))
        g.circle(at: Point(224, 144), radius: 24, with: .solid(orange))
        g.line(from: Point(264, 168), to: Point(300, 120), width: 3, with: .solid(ink))
    }

    private func gradients(_ g: inout GraphicsContext) {
        text("02  GRADIENTS", 336, 84, ink, &g)
        g.fill(
            Rect(336, 120, 128, 48),
            with: .linear(Point(336.5, 144), Point(463.5, 144), blue, Color(97, 227, 188)))
        g.fill(
            Rect(480, 120, 128, 48),
            with: .radial(Point(532.5, 138.5), 64, Color(255, 228, 129), Color(199, 48, 66)))
    }

    private func layers(_ g: inout GraphicsContext) {
        text("03  SOURCE OVER", 32, 212, ink, &g)

        for x: Float in [32, 176] {
            g.fill(Rect(x, 244, 128, 72), with: .solid(x == 32 ? Color(255, 255, 255) : ink))
            g.circle(at: Point(x + 48, 280), radius: 29, with: .solid(Color(36, 111, 240, 178)))
            g.circle(at: Point(x + 80, 280), radius: 29, with: .solid(Color(255, 85, 40, 160)))
        }
    }

    private func silhouette(_ g: inout GraphicsContext) {
        text("04  EVEN-ODD", 336, 212, ink, &g)
        var path = Path()
        path.move(to: Point(336, 294))
        path.cubic(Point(384, 310), Point(422, 240), to: Point(493, 240))
        path.cubic(Point(551, 240), Point(550, 292), to: Point(608, 255))
        path.cubic(Point(563, 346), Point(506, 270), to: Point(452, 300))
        path.cubic(Point(413, 322), Point(362, 325), to: Point(336, 294))
        path.close()
        path.move(to: Point(453, 277))
        path.cubic(Point(474, 257), Point(499, 252), to: Point(513, 272))
        path.cubic(Point(489, 266), Point(474, 281), to: Point(453, 277))
        path.close()
        g.fill(path, with: .solid(blue))
    }

    private func transforms(_ g: inout GraphicsContext) throws(GraphicsError) {
        text("05  TRANSFORM + CLIP", 32, 352, ink, &g)
        motif(56, ink, &g)
        g.save()
        g.concatenate(.translation(Vector(128, 416)))
        g.concatenate(try .rotation(sine: 0.6, cosine: 0.8))
        g.concatenate(.scale(1.25, 1.25))
        motif(0, blue, &g, y: 0)
        g.restore()
        g.save()
        g.clip(to: Rect(174, 384, 60, 64))
        g.save()
        g.clip(to: Rect(168, 390, 52, 50))
        g.concatenate(.translation(Vector(204, 416)))
        g.concatenate(.scale(1.6, 1.6))
        motif(0, teal, &g, y: 0)
        g.restore()
        g.restore()
        motif(280, orange, &g)
    }

    private func motif(_ x: Float, _ color: Color, _ g: inout GraphicsContext, y: Float = 416) {
        var path = Path()
        path.move(to: Point(x - 24, y - 22))
        path.line(to: Point(x, y - 22))
        path.line(to: Point(x + 24, y))
        path.line(to: Point(x, y + 22))
        path.line(to: Point(x - 24, y + 22))
        path.line(to: Point(x, y))
        path.close()
        g.fill(path, with: .solid(color))
    }

    private func masks(_ g: inout GraphicsContext) {
        text("06  GLYPH MASKS", 336, 352, ink, &g)
        text("Aa Bb", 336, 386, ink, &g, large: true)
        text("012345", 432, 386, teal, &g, large: true)
        g.save()
        g.clip(to: Rect(544, 386, 58, 32))
        text("WXYZ", 544, 386, orange, &g, large: true)
        g.restore()
        text("Terminus  /  8x16 + 16x32", 336, 432, blue, &g)
    }

    /// Converts the selected strike's high bits to coverage. Unsupported bytes use '?'.
    private func text(
        _ string: String, _ x: Float, _ y: Float, _ color: Color, _ g: inout GraphicsContext, large: Bool = false
    ) {
        let height = large ? 32 : 16
        let width = height / 2
        let rows = large ? self.large : small
        var mask = [UInt8](repeating: 0, count: width * height)
        var cursor = x

        for byte in string.utf8 {
            let code = (32...126).contains(byte) ? Int(byte) : 63

            if code != 32 {
                for row in 0..<height {
                    let bits = rows[(code - 32) * height + row]

                    for column in 0..<width {
                        mask[row * width + column] = bits & (0x8000 >> column) == 0 ? 0 : 255
                    }
                }

                g.mask(
                    mask.span, width: width, height: height, rowBytes: width, at: Point(cursor, y),
                    with: .solid(color))
            }

            cursor += Float(width)
        }
    }
}
