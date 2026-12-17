/// One history for each persistent output buffer. Start a fresh history after replacing its storage.
public struct LayerOutput {
    /// CPU work for this pass, independent of the display transport.
    public struct Work {
        /// Output pixels restored to the background.
        public let cleared: Int

        /// Image samples blended, including overlaps.
        public fileprivate(set) var sampled = 0
    }

    /// The two image slots share one tightly packed premultiplied BGRA8 layout.
    public static let imageWidth = 320
    public static let imageHeight = 240

    /// Bytes in a single client image.
    public static var imageBytes: Int { imageWidth * imageHeight * 4 }

    private let target: RasterTarget
    private let viewport: AffineTransform
    private let toScene: AffineTransform
    private let screen: Rect
    private var previous: LayerScene?

    /// Map the logical canvas into the actual backing size at the window's current scale.
    public init(width: Int, height: Int, scale: Float = 1) throws(GraphicsError) {
        guard (1...8192).contains(width), (1...8192).contains(height), scale > 0 else { throw .invalidLayout }

        target = RasterTarget(width: width, height: height, rowBytes: width * 4, format: .bgrx8)
        screen = Rect(0, 0, Float(width), Float(height))
        viewport = AffineTransform(
            a: scale, d: scale, tx: (Float(width) - 640 * scale) / 2, ty: (Float(height) - 480 * scale) / 2)
        toScene = try viewport.inverted()
    }

    /// No bytes change on refusal. A retained scene snapshot covers skipped commits and buffer swaps.
    public mutating func draw(
        _ scene: LayerScene, back: Span<UInt8>, front: Span<UInt8>, into bytes: inout MutableSpan<UInt8>
    ) throws(GraphicsError) -> Work {
        guard target.fits(bytes.count), back.count == Self.imageBytes, front.count == Self.imageBytes else {
            throw .invalidLayout
        }

        let damage = dirty(in: scene)
        let region = PixelRegion(damage, target)
        var work = Work(cleared: region.columns.count * region.rows.count)

        for y in region.rows {
            for x in region.columns {
                let i = y * target.rowBytes + x * 4
                bytes[i] = 45
                bytes[i + 1] = 32
                bytes[i + 2] = 24
                bytes[i + 3] = 0
            }
        }

        for layer in scene.drawing {
            guard let bounds = layer.bounds, layer.opacity > 0 else { continue }
            let area = PixelRegion(device(bounds).intersection(damage), target)
            if area.columns.isEmpty || area.rows.isEmpty { continue }

            if layer.owner == .back {
                work.sampled += paint(layer, in: scene, from: back, over: area, into: &bytes)
            } else {
                work.sampled += paint(layer, in: scene, from: front, over: area, into: &bytes)
            }
        }

        previous = scene
        return work
    }

    /// Round before union and clipping so a fractional empty region never acquires an extra pixel.
    private func device(_ bounds: Rect) -> Rect {
        let low = viewport.apply(bounds.origin)
        let high = viewport.apply(Point(bounds.right, bounds.bottom))
        let x = max(0, min(screen.right, low.x.rounded(.down)))
        let y = max(0, min(screen.bottom, low.y.rounded(.down)))

        return Rect(
            x, y, max(0, min(screen.right, high.x.rounded(.up)) - x),
            max(0, min(screen.bottom, high.y.rounded(.up)) - y))
    }

    /// Include siblings and descendants of a changed owner, even if their own records did not change.
    private func dirty(in scene: LayerScene) -> Rect {
        guard let previous else { return screen }
        var x = screen.right
        var y = screen.bottom
        var right: Float = 0
        var bottom: Float = 0

        for snapshot in [previous, scene] {
            for layer in snapshot.drawing {
                let index = layer.owner.rawValue
                guard previous.revisions[index] !== scene.revisions[index], let bounds = layer.bounds else { continue }

                let rect = device(bounds)
                if rect.isEmpty { continue }
                x = min(x, rect.origin.x)
                y = min(y, rect.origin.y)
                right = max(right, rect.right)
                bottom = max(bottom, rect.bottom)
            }
        }

        return Rect(x, y, max(0, right - x), max(0, bottom - y))
    }

    private func paint(
        _ layer: PlacedLayer, in scene: LayerScene, from image: Span<UInt8>, over area: PixelRegion,
        into bytes: inout MutableSpan<UInt8>
    ) -> Int {
        var count = 0
        let width = layer.size.width
        let height = layer.size.height

        for y in area.rows {
            for x in area.columns {
                let point = toScene.apply(Point(Float(x) + 0.5, Float(y) + 0.5))
                let local = layer.inverse.apply(point)
                guard local.x >= 0, local.y >= 0, local.x < width, local.y < height,
                    layer.clip?.contains(local) != false, visible(point, under: layer.parent, in: scene)
                else { continue }

                let u = min(Self.imageWidth - 1, Int(local.x / width * Float(Self.imageWidth)))
                let v = min(Self.imageHeight - 1, Int(local.y / height * Float(Self.imageHeight)))
                let pixel = Pixel(image: image, at: 4 * (v * Self.imageWidth + u), opacity: layer.opacity)
                pixel.blend(at: y * target.rowBytes + x * 4, in: &bytes, format: .bgrx8)
                count += 1
            }
        }

        return count
    }

    private func visible(_ point: Point, under parent: Int?, in scene: LayerScene) -> Bool {
        var index = parent

        while let current = index {
            let ancestor = scene.drawing[current]
            if let clip = ancestor.clip, !clip.contains(ancestor.inverse.apply(point)) { return false }
            index = ancestor.parent
        }

        return true
    }
}
