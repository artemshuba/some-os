/// A closed shape on the screen: curves in order, each ending where the next starts and the last
/// where the first starts. ``OutlineFiller`` fills one.
protocol Outline {
    /// How many curves it has.
    var curveCount: Int { get }

    /// Curve `index`, in screen pixels.
    func curve(_ index: Int) -> Cubic
}
