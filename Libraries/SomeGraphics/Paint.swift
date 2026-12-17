/// Color evaluated at the pixel center in the shape's local coordinates.
public enum Paint {
    /// Constant straight color.
    case solid(Color)
    /// Two stops along the line, clamped outside the segment.
    case linear(Point, Point, Color, Color)
    /// Two stops at the center and outer radius.
    case radial(Point, Float, Color, Color)

    /// A zero-length gradient selects the last stop.
    var isValid: Bool {
        switch self {
        case .solid: true
        case .linear(let start, let end, _, _): start.isValid && end.isValid
        case .radial(let center, let radius, _, _): center.isValid && radius >= 0 && radius <= Point.limit
        }
    }

    /// Interpolates premultiplied stops before applying the coverage once.
    func sample(_ p: Point, coverage: Int) -> Pixel {
        switch self {
        case .solid(let color):
            return Pixel(color, coverage: coverage)
        case .linear(let start, let end, let first, let last):
            let x = end.x - start.x
            let y = end.y - start.y
            let lengthSquared = x * x + y * y
            let dot = (p.x - start.x) * x + (p.y - start.y) * y
            let t = lengthSquared > 0 ? dot / lengthSquared : 1
            return Pixel(first, last, fraction: t, coverage: coverage)
        case .radial(let center, let radius, let first, let last):
            let x = p.x - center.x
            let y = p.y - center.y
            let t = radius > 0 ? (x * x + y * y).squareRoot() / radius : 1
            return Pixel(first, last, fraction: t, coverage: coverage)
        }
    }
}
