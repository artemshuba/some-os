/// A straight piece of an outline's border, kept top end first: what ``OutlineFiller`` crosses.
struct Edge {
    /// Its upper end.
    let top: Point

    /// Its lower end.
    let bottom: Point

    /// The edge between `one` and `other`, either way round; nil when they lie on one row, as a
    /// level edge crosses no row of samples.
    init?(_ one: Point, _ other: Point) {
        guard one.y != other.y else {
            return nil
        }

        top = one.y < other.y ? one : other
        bottom = one.y < other.y ? other : one
    }

    /// Where the edge crosses the row at `y`, or nil when it does not. It counts its top end and
    /// not its bottom, so that a row through the end two edges share crosses the border as the
    /// even-odd rule needs: once where the border goes on downwards, twice or not at all where it
    /// turns back.
    func crossing(at y: Float) -> Float? {
        guard top.y <= y, y < bottom.y else {
            return nil
        }

        return top.x + (y - top.y) * (bottom.x - top.x) / (bottom.y - top.y)
    }
}
