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

    private var previousCursor: Point?

    /// Project the physical pixel center through the same viewport used for sampling.
    public func logical(_ pixel: Point) -> Point {
        toScene.apply(Point(pixel.x.rounded(.down) + 0.5, pixel.y.rounded(.down) + 0.5))
    }

    /// The caller serializes picking with the fence for this buffer.
    public func hit(_ pixel: Point) -> LayerID.Owner? {
        guard let scene = previous, screen.contains(pixel) else { return nil }
        let point = logical(pixel)
        for layer in scene.drawing.reversed() where layer.bounds != nil && layer.opacity > 0 {
            if sample(point, on: layer, in: scene) != nil { return layer.owner }
        }
        return nil
    }

    /// Presentation value for a drag that interrupts a running animation.
    public func translation(_ id: LayerID) -> Point? {
        guard let layer = try? previous?.placement(id, by: id.owner) else { return nil }
        return Point(layer.transform.tx, layer.transform.ty)
    }

    /// Map the logical canvas into the actual backing size at the window's current scale.
    public init(width: Int, height: Int, scale: Float = 1, logicalSize: DesktopSize = .demo) throws(GraphicsError) {
        guard (1...8192).contains(width), (1...8192).contains(height), scale > 0 else { throw .invalidLayout }

        target = RasterTarget(width: width, height: height, rowBytes: width * 4, format: .bgrx8)
        screen = Rect(0, 0, Float(width), Float(height))
        viewport = AffineTransform(
            a: scale, d: scale, tx: (Float(width) - Float(logicalSize.width) * scale) / 2,
            ty: (Float(height) - Float(logicalSize.height) * scale) / 2)
        toScene = try viewport.inverted()
    }

    /// No bytes change on refusal. A retained scene snapshot covers skipped commits and buffer swaps.
    public mutating func draw(
        _ scene: LayerScene, back: Span<UInt8>, front: Span<UInt8>, into bytes: inout MutableSpan<UInt8>,
        cursor: Point? = nil
    ) throws(GraphicsError) -> Work {
        guard target.fits(bytes.count), back.count == Self.imageBytes, front.count == Self.imageBytes else {
            throw .invalidLayout
        }

        let tip = cursor.flatMap { screen.contains($0) ? Point($0.x.rounded(.down), $0.y.rounded(.down)) : nil }
        let damage = dirty(in: scene, cursor: tip)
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

        paintCursor(tip, into: &bytes)
        previousCursor = tip
        previous = scene
        return work
    }

    /// A desktop uses the same picking history and final cursor plane, with native client sizes.
    public mutating func desktop(
        _ manager: WindowManager, wallpaper: Span<UInt8>, back: Span<UInt8>, front: Span<UInt8>,
        font: [UInt16], into bytes: inout MutableSpan<UInt8>
    ) throws(GraphicsError) {
        guard target.width == manager.size.width, target.height == manager.size.height,
            viewport == AffineTransform(), target.fits(bytes.count), wallpaper.count >= manager.size.byteCount,
            let scene = try? manager.scene()
        else { throw .invalidLayout }

        let canvas = WindowCanvas(width: target.width, height: target.height, font: font)
        for i in 0..<manager.size.byteCount { bytes[i] = wallpaper[i] }
        for layer in scene.drawing {
            if layer.owner == .front {
                try canvas.window(.front, manager, front, &bytes)
            } else {
                try canvas.window(.back, manager, back, &bytes)
            }
        }
        canvas.strip(manager, &bytes)
        paintCursor(manager.cursor, into: &bytes)
        previousCursor = manager.cursor
        previous = scene
    }

    /// The cursor is output-owned, never a hit target or part of a client image.
    private func paintCursor(_ tip: Point?, into bytes: inout MutableSpan<UInt8>) {
        guard let tip, screen.contains(tip) else { return }
        for dy in 0..<16 {
            for dx in 0...(dy / 2) {
                let x = Int(tip.x) + dx
                let y = Int(tip.y) + dy
                guard x < target.width, y < target.height else { continue }
                let color: UInt8 = dx == 0 || dx == dy / 2 || dy == 15 ? 8 : 255
                let i = y * target.rowBytes + x * 4
                bytes[i] = color
                bytes[i + 1] = color
                bytes[i + 2] = color
            }
        }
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
    private func dirty(in scene: LayerScene, cursor: Point?) -> Rect {
        guard let previous else { return screen }
        var x = screen.right
        var y = screen.bottom
        var right: Float = 0
        var bottom: Float = 0

        if previousCursor != cursor {
            for tip in [previousCursor, cursor] {
                guard let tip else { continue }
                x = min(x, tip.x)
                y = min(y, tip.y)
                right = max(right, tip.x + 8)
                bottom = max(bottom, tip.y + 16)
            }
        }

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
                guard let local = sample(point, on: layer, in: scene) else { continue }

                let u = min(Self.imageWidth - 1, Int(local.x / width * Float(Self.imageWidth)))
                let v = min(Self.imageHeight - 1, Int(local.y / height * Float(Self.imageHeight)))
                let pixel = Pixel(image: image, at: 4 * (v * Self.imageWidth + u), opacity: layer.opacity)
                pixel.blend(at: y * target.rowBytes + x * 4, in: &bytes, format: .bgrx8)
                count += 1
            }
        }

        return count
    }

    private func sample(_ point: Point, on layer: PlacedLayer, in scene: LayerScene) -> Point? {
        let local = layer.inverse.apply(point)
        guard local.x >= 0, local.y >= 0, local.x < layer.size.width, local.y < layer.size.height,
            layer.clip?.contains(local) != false
        else { return nil }
        var index = layer.parent

        while let current = index {
            let ancestor = scene.drawing[current]
            if let clip = ancestor.clip, !clip.contains(ancestor.inverse.apply(point)) { return nil }
            index = ancestor.parent
        }

        return local
    }
}
