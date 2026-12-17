/// Half-open bounds. The bottom and right edges belong to the next rectangle.
public struct Rect: BitwiseCopyable, Equatable, Sendable {
    /// Top left corner.
    public let origin: Point

    /// Extents along the coordinate axes.
    public let size: Size

    /// Whether there are no points to fill.
    public var isEmpty: Bool { size.width <= 0 || size.height <= 0 }

    /// Excluded horizontal endpoint.
    var right: Float { origin.x + size.width }

    /// Excluded vertical endpoint.
    var bottom: Float { origin.y + size.height }

    /// Both corners must be within the drawing range.
    var isValid: Bool { origin.isValid && Point(right, bottom).isValid }

    public init(_ x: Float, _ y: Float, _ width: Float, _ height: Float) {
        origin = Point(x, y)
        size = Size(width, height)
    }

    /// Intersection including an empty result for touching edges.
    public func intersection(_ other: Rect) -> Rect {
        let x = max(origin.x, other.origin.x)
        let y = max(origin.y, other.origin.y)

        return Rect(x, y, max(0, min(right, other.right) - x), max(0, min(bottom, other.bottom) - y))
    }

    /// Membership at a sample center.
    public func contains(_ point: Point) -> Bool {
        point.x >= origin.x && point.x < right && point.y >= origin.y && point.y < bottom
    }
}
