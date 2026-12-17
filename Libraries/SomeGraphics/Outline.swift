/// Closed edges in device space, built before any destination bytes are lent.
struct Outline {
    /// A half-open vertical interval avoids double crossings at a vertex.
    struct Edge {
        let start: Point
        let end: Point

        /// The intersection with a sample row, absent for horizontal and nonintersecting edges.
        func crossing(_ y: Float) -> Float? {
            guard (start.y <= y) != (end.y <= y) else { return nil }

            return start.x + (end.x - start.x) * ((y - start.y) / (end.y - start.y))
        }
    }

    /// Hard stack bound for recursive de Casteljau subdivision.
    private static let maximumDepth = 8

    /// Maximum squared distance from each inner control to its linear counterpart, in pixels.
    private static let toleranceSquared: Float = 0.015625

    /// Retained edges shared by all replays.
    private(set) var edges: [Edge] = []

    /// Device extent for clipping the scan.
    private(set) var bounds = Rect(0, 0, 0, 0)

    private let limit: Int

    /// Refuses unclosed contours, invalid coordinates and exhausted subdivision budgets.
    init(_ path: Path, transform: AffineTransform, limit: Int) throws(GraphicsError) {
        self.limit = limit
        guard !path.exceededLimit else { throw .limitExceeded }

        var first: Point?
        var last = Point(0, 0)

        for segment in path.segments {
            switch segment {
            case .move(let p):
                guard first == nil else { throw .invalidPath }
                last = try Self.vertex(p, transform)
                first = last
            case .line(let p):
                guard first != nil else { throw .invalidPath }
                let end = try Self.vertex(p, transform)
                try add(last, end)
                last = end
            case .cubic(let p, let q, let r):
                guard first != nil else { throw .invalidPath }
                let end = try Self.vertex(r, transform)
                try flatten(last, Self.vertex(p, transform), Self.vertex(q, transform), end, depth: 0)
                last = end
            case .close:
                guard let start = first else { throw .invalidPath }
                try add(last, start)
                first = nil
            }
        }

        guard first == nil else { throw .invalidPath }
        measure()
    }

    private static func vertex(_ point: Point, _ transform: AffineTransform) throws(GraphicsError) -> Point {
        let result = transform.apply(point)
        guard point.isValid, result.isValid else { throw .invalidGeometry }

        return result
    }

    private static func middle(_ a: Point, _ b: Point) -> Point {
        Point((a.x + b.x) / 2, (a.y + b.y) / 2)
    }

    private static func nearChord(_ control: Point, _ a: Point, _ b: Point) -> Bool {
        let dx = control.x - (2 * a.x + b.x) / 3
        let dy = control.y - (2 * a.y + b.y) / 3

        return dx * dx + dy * dy <= toleranceSquared
    }

    private mutating func flatten(_ a: Point, _ b: Point, _ c: Point, _ d: Point, depth: Int) throws(GraphicsError) {
        if Self.nearChord(b, a, d) && Self.nearChord(c, d, a) {
            try add(a, d)
            return
        }

        guard depth < Self.maximumDepth else { throw .limitExceeded }

        let ab = Self.middle(a, b)
        let bc = Self.middle(b, c)
        let cd = Self.middle(c, d)
        let left = Self.middle(ab, bc)
        let right = Self.middle(bc, cd)
        let center = Self.middle(left, right)
        try flatten(a, ab, left, center, depth: depth + 1)
        try flatten(center, right, cd, d, depth: depth + 1)
    }

    private mutating func add(_ start: Point, _ end: Point) throws(GraphicsError) {
        guard edges.count < limit else { throw .limitExceeded }

        edges.append(Edge(start: start, end: end))
    }

    private mutating func measure() {
        guard let start = edges.first?.start else { return }

        var low = start
        var high = start

        for edge in edges {
            low = Point(min(low.x, edge.end.x), min(low.y, edge.end.y))
            high = Point(max(high.x, edge.end.x), max(high.y, edge.end.y))
        }

        bounds = Rect(low.x, low.y, high.x - low.x, high.y - low.y)
    }
}
