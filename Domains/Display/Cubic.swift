/// A cubic Bézier curve, the piece every outline is made of: it starts at ``start``, leaves towards
/// ``firstControl``, arrives from ``secondControl`` and ends at ``end``. A straight piece has its
/// controls on the line.
struct Cubic {
    /// The weight of the inner points' terms: the binomial coefficient 3 of a cubic.
    private static let innerWeight: Float = 3

    /// Where it starts.
    let start: Point

    /// The control it leaves towards.
    let firstControl: Point

    /// The control it arrives from.
    let secondControl: Point

    /// Where it ends.
    let end: Point

    /// The curve through these four points, in order.
    init(_ start: Point, _ firstControl: Point, _ secondControl: Point, _ end: Point) {
        self.start = start
        self.firstControl = firstControl
        self.secondControl = secondControl
        self.end = end
    }

    /// The straight piece from `start` to `end`.
    static func line(from start: Point, to end: Point) -> Cubic {
        Cubic(start, start, end, end)
    }

    /// The point a fraction `t` of the way along, from 0 at the start to 1 at the end.
    func point(at t: Float) -> Point {
        let rest = 1 - t
        let startWeight = rest * rest * rest
        let firstWeight = Self.innerWeight * rest * rest * t
        let secondWeight = Self.innerWeight * rest * t * t
        let endWeight = t * t * t

        return Point(
            startWeight * start.x + firstWeight * firstControl.x + secondWeight * secondControl.x
                + endWeight * end.x,
            startWeight * start.y + firstWeight * firstControl.y + secondWeight * secondControl.y
                + endWeight * end.y)
    }

    /// This curve scaled by `scale` about the origin, then moved by `offset`.
    func scaled(by scale: Float, movedBy offset: Point) -> Cubic {
        Cubic(
            start.scaled(by: scale, movedBy: offset),
            firstControl.scaled(by: scale, movedBy: offset),
            secondControl.scaled(by: scale, movedBy: offset),
            end.scaled(by: scale, movedBy: offset))
    }
}
