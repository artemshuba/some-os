/// Records a bounded list. The first refusal sticks until the caller starts a new context.
public struct GraphicsContext {
    /// A clip is already in device space when it enters the stack.
    private struct State {
        var transform: AffineTransform
        var clip = Rect(0, 0, Point.limit, Point.limit)
    }

    /// Includes invisible shapes to bound the number of submitted draw operations.
    public static let maximumCommands = 192

    /// Maximum nested state saves.
    public static let maximumDepth = 8

    /// Total flattened edges across every path.
    public static let maximumEdges = 512

    /// Maximum retained mask samples including any repeated glyphs.
    public static let maximumMaskBytes = 24_576

    /// The earliest recording error, also returned by finish().
    public private(set) var error: GraphicsError?

    private var state: State
    private var stack: [State] = []
    private var commands: [DrawList.Command] = []
    private var remainingEdges = Self.maximumEdges
    private var remainingBytes = Self.maximumMaskBytes

    /// The outer scale is applied once, before any user state.
    public init(deviceScale: Float = 1) {
        let transform = AffineTransform.scale(deviceScale, deviceScale)
        state = State(transform: transform)

        if deviceScale <= 0 || (try? transform.inverted()) == nil {
            error = .invalidGeometry
        }
    }

    /// Saves both the current transform and the frozen clip.
    public mutating func save() {
        guard error == nil else { return }
        guard stack.count < Self.maximumDepth else {
            error = .limitExceeded
            return
        }

        stack.append(state)
    }

    /// Restores the innermost matching save.
    public mutating func restore() {
        guard error == nil else { return }
        guard let saved = stack.popLast() else {
            error = .unbalancedState
            return
        }

        state = saved
    }

    /// Appends a local transform on the right of the current matrix.
    public mutating func concatenate(_ transform: AffineTransform) {
        guard error == nil else { return }

        let combined = state.transform.concatenating(transform)
        guard (try? transform.inverted()) != nil, (try? combined.inverted()) != nil else {
            error = .invalidGeometry
            return
        }

        state.transform = combined
    }

    /// Intersects in device space immediately. A rotated clip cannot silently grow.
    public mutating func clip(to rect: Rect) {
        guard error == nil else { return }
        guard state.transform.preservesAxes else {
            error = .unsupportedClip
            return
        }

        do {
            state.clip = state.clip.intersection(try state.transform.bounds(of: rect))
        } catch {
            self.error = error
        }
    }

    /// Fills a rectangle, optionally with a circular corner radius in local units.
    public mutating func fill(_ rect: Rect, radius: Float = 0, with paint: Paint) {
        guard accepts(paint) else { return }
        guard radius.isFinite, radius >= 0 else {
            error = .invalidGeometry
            return
        }

        do {
            let bounds = try state.transform.bounds(of: rect)
            let corner = min(radius, min(rect.size.width, rect.size.height) / 2)
            let matrix = state.transform
            let aligned = corner == 0 && matrix.b == 0 && matrix.c == 0 && matrix.a > 0 && matrix.d > 0
            try append(aligned ? .aligned : .rounded(rect, corner), bounds, paint)
        } catch {
            self.error = error
        }
    }

    /// A circle is a fully rounded square.
    public mutating func circle(at center: Point, radius: Float, with paint: Paint) {
        fill(Rect(center.x - radius, center.y - radius, 2 * radius, 2 * radius), radius: radius, with: paint)
    }

    /// A butt-ended segment. Coincident endpoints have no area.
    public mutating func line(from a: Point, to b: Point, width: Float, with paint: Paint) {
        guard accepts(paint) else { return }
        guard a.isValid, b.isValid, width > 0, width <= Point.limit else {
            error = .invalidGeometry
            return
        }

        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return }

        let x = -dy * width / (2 * length)
        let y = dx * width / (2 * length)
        var path = Path()
        path.move(to: Point(a.x + x, a.y + y))
        path.line(to: Point(b.x + x, b.y + y))
        path.line(to: Point(b.x - x, b.y - y))
        path.line(to: Point(a.x - x, a.y - y))
        path.close()
        fill(path, with: paint)
    }

    /// Flattens all subpaths under the current matrix before accepting the command.
    public mutating func fill(_ path: Path, with paint: Paint) {
        guard accepts(paint) else { return }

        do {
            let outline = try Outline(path, transform: state.transform, limit: remainingEdges)
            try append(.path(outline), outline.bounds, paint)
            remainingEdges -= outline.edges.count
        } catch {
            self.error = error
        }
    }

    /// Copies only visible coverage bytes. The source span can expire immediately.
    public mutating func mask(
        _ samples: Span<UInt8>, width: Int, height: Int, rowBytes: Int, at origin: Point, with paint: Paint
    ) {
        guard accepts(paint) else { return }
        guard RasterTarget.fits(width: width, height: height, pitch: rowBytes, stride: 1, count: samples.count) else {
            error = .invalidLayout
            return
        }
        guard width <= remainingBytes / height else {
            error = .limitExceeded
            return
        }

        do {
            let bounds = try state.transform.bounds(of: Rect(origin.x, origin.y, Float(width), Float(height)))
            var bytes: [UInt8] = []
            bytes.reserveCapacity(width * height)

            for y in 0..<height {
                for x in 0..<width {
                    bytes.append(samples[y * rowBytes + x])
                }
            }

            try append(.mask(origin, width, height, bytes), bounds, paint)
            remainingBytes -= bytes.count
        } catch {
            self.error = error
        }
    }

    /// Only a complete, balanced list is replayable.
    public consuming func finish() throws(GraphicsError) -> DrawList {
        if let error { throw error }
        guard stack.isEmpty else { throw .unbalancedState }

        return DrawList(commands: commands)
    }

    private mutating func accepts(_ paint: Paint) -> Bool {
        guard error == nil else { return false }
        guard commands.count < Self.maximumCommands else {
            error = .limitExceeded
            return false
        }
        guard paint.isValid else {
            error = .invalidGeometry
            return false
        }

        return true
    }

    private mutating func append(_ shape: DrawList.Shape, _ bounds: Rect, _ paint: Paint) throws(GraphicsError) {
        let inverse = try state.transform.inverted()
        commands.append(
            DrawList.Command(
                shape: shape, paint: paint, inverse: inverse, clip: state.clip,
                bounds: state.clip.intersection(bounds)))
    }
}
