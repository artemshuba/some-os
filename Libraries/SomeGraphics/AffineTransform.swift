/// Two column vectors followed by a translation. Positive angles turn clockwise.
public struct AffineTransform: BitwiseCopyable, Equatable, Sendable {
    /// First column.
    public let a: Float
    public let b: Float

    /// Second column.
    public let c: Float
    public let d: Float

    /// Translation in the output coordinate system.
    public let tx: Float
    public let ty: Float

    /// Includes quarter turns and reflections.
    var preservesAxes: Bool { (b == 0 && c == 0) || (a == 0 && d == 0) }

    private var isBounded: Bool {
        Point(a, b).isValid && Point(c, d).isValid && Point(tx, ty).isValid
    }

    /// Defaults to the identity.
    public init(a: Float = 1, b: Float = 0, c: Float = 0, d: Float = 1, tx: Float = 0, ty: Float = 0) {
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.tx = tx
        self.ty = ty
    }

    /// Moves the origin by the supplied vector.
    public static func translation(_ by: Vector) -> Self {
        Self(tx: by.dx, ty: by.dy)
    }

    /// Scales the two axes independently.
    public static func scale(_ x: Float, _ y: Float) -> Self {
        Self(a: x, d: y)
    }

    /// Accepts a unit direction within single-precision rounding error.
    public static func rotation(sine: Float, cosine: Float) throws(GraphicsError) -> Self {
        guard abs(sine * sine + cosine * cosine - 1) <= 8 * Float.ulpOfOne else { throw .invalidGeometry }

        return Self(a: cosine, b: sine, c: -sine, d: cosine)
    }

    /// Applies this matrix to a column point.
    public func apply(_ p: Point) -> Point {
        Point(a * p.x + c * p.y + tx, b * p.x + d * p.y + ty)
    }

    /// Postmultiplies by the new local transform.
    public func concatenating(_ t: Self) -> Self {
        Self(
            a: a * t.a + c * t.b, b: b * t.a + d * t.b,
            c: a * t.c + c * t.d, d: b * t.c + d * t.d,
            tx: a * t.tx + c * t.ty + tx, ty: b * t.tx + d * t.ty + ty)
    }

    /// Refuses singular matrices and transformations outside the supported range in either direction.
    public func inverted() throws(GraphicsError) -> Self {
        let det = a * d - b * c
        guard isBounded, det != 0 else { throw .invalidGeometry }

        let inverse = Self(
            a: d / det, b: -b / det, c: -c / det, d: a / det,
            tx: (c * ty - d * tx) / det, ty: (b * tx - a * ty) / det)
        guard inverse.isBounded else { throw .invalidGeometry }

        return inverse
    }

    /// Enclosing device bounds. Only axis-preserving transformations use these as an exact clip.
    func bounds(of rect: Rect) throws(GraphicsError) -> Rect {
        guard rect.isValid else { throw .invalidGeometry }
        if rect.isEmpty { return Rect(0, 0, 0, 0) }

        let p = apply(rect.origin)
        let q = apply(Point(rect.right, rect.origin.y))
        let r = apply(Point(rect.origin.x, rect.bottom))
        let s = apply(Point(rect.right, rect.bottom))
        guard p.isValid, q.isValid, r.isValid, s.isValid else { throw .invalidGeometry }

        let x = min(p.x, q.x, r.x, s.x)
        let y = min(p.y, q.y, r.y, s.y)

        return Rect(x, y, max(p.x, q.x, r.x, s.x) - x, max(p.y, q.y, r.y, s.y) - y)
    }
}
