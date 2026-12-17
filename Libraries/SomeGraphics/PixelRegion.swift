/// Whole destination pixels touching clipped, finite device bounds.
struct PixelRegion {
    /// Columns touched by at least part of the continuous bounds.
    let columns: Range<Int>

    /// Rows touched by at least part of the continuous bounds.
    let rows: Range<Int>

    /// Recorded bounds are nonnegative and limited by Point.limit before conversion.
    init(_ bounds: Rect, _ target: RasterTarget) {
        let left = min(target.width, Int(bounds.origin.x))
        let top = min(target.height, Int(bounds.origin.y))
        columns = left..<max(left, min(target.width, Int(bounds.right.rounded(.up))))
        rows = top..<max(top, min(target.height, Int(bounds.bottom.rounded(.up))))
    }
}
