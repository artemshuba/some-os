/// Bounded, explicitly closed subpaths filled with the even-odd rule.
public struct Path {
    /// Local vertices. Curves are flattened after the final device transform is known.
    enum Segment {
        case move(Point)
        case line(Point)
        case cubic(Point, Point, Point)
        case close
    }

    /// A source limit independent of the number of edges after subdivision.
    private static let maximumSegments = 128

    /// Commands retained in insertion order.
    private(set) var segments: [Segment] = []

    /// A rejected suffix also invalidates the prefix.
    private(set) var exceededLimit = false

    public init() {}

    /// Starts a new contour after the previous one has closed.
    public mutating func move(to point: Point) {
        append(.move(point))
    }

    /// Adds a straight edge.
    public mutating func line(to point: Point) {
        append(.line(point))
    }

    /// Adds a cubic Bézier segment.
    public mutating func cubic(_ first: Point, _ second: Point, to end: Point) {
        append(.cubic(first, second, end))
    }

    /// Returns to the contour's starting vertex.
    public mutating func close() {
        append(.close)
    }

    private mutating func append(_ segment: Segment) {
        guard segments.count < Self.maximumSegments else {
            exceededLimit = true
            return
        }

        segments.append(segment)
    }
}
