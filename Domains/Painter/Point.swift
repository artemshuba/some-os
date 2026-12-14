/// A point on the screen or in an outline's own units, x to the right and y down.
struct Point {
    /// How far right it lies.
    let x: Float

    /// How far down it lies.
    let y: Float

    /// The point at `x` and `y`.
    init(_ x: Float, _ y: Float) {
        self.x = x
        self.y = y
    }

    /// This point scaled by `scale` about the origin, then moved by `offset`.
    func scaled(by scale: Float, movedBy offset: Point) -> Point {
        Point(x * scale + offset.x, y * scale + offset.y)
    }
}
