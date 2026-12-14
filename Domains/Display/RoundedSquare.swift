/// A square with rounded corners, the ground of the Swift logo: four sides, and four corners, each
/// a quarter of a circle drawn as one cubic curve.
struct RoundedSquare: Outline {
    /// How far along its tangent each control of a quarter circle lies, as a share of the radius:
    /// 4/3 · (√2 − 1), the cubic closest to the arc.
    private static let quarterCircleControl: Float = 0.552_285

    /// How many curves it has: a side, then a corner, four times.
    private static let curves = 8

    /// Where its middle lies.
    let centre: Point

    /// Half its side.
    let halfSide: Float

    /// The radius of its corners.
    let radius: Float

    var curveCount: Int {
        Self.curves
    }

    /// Curve `index`, clockwise from the top side: the sides have even indices, and each corner
    /// follows its side.
    func curve(_ index: Int) -> Cubic {
        let near = halfSide - radius
        let reach = radius * (1 - Self.quarterCircleControl)

        switch index {
        case 0: return .line(from: at(-near, -halfSide), to: at(near, -halfSide))
        case 1:
            return Cubic(
                at(near, -halfSide), at(halfSide - reach, -halfSide), at(halfSide, -halfSide + reach),
                at(halfSide, -near))
        case 2: return .line(from: at(halfSide, -near), to: at(halfSide, near))
        case 3:
            return Cubic(
                at(halfSide, near), at(halfSide, halfSide - reach), at(halfSide - reach, halfSide), at(near, halfSide))
        case 4: return .line(from: at(near, halfSide), to: at(-near, halfSide))
        case 5:
            return Cubic(
                at(-near, halfSide), at(-halfSide + reach, halfSide), at(-halfSide, halfSide - reach),
                at(-halfSide, near))
        case 6: return .line(from: at(-halfSide, near), to: at(-halfSide, -near))
        default:
            return Cubic(
                at(-halfSide, -near), at(-halfSide, -halfSide + reach), at(-halfSide + reach, -halfSide),
                at(-near, -halfSide))
        }
    }

    /// The point `x` right of its middle and `y` below it.
    private func at(_ x: Float, _ y: Float) -> Point {
        Point(centre.x + x, centre.y + y)
    }
}
