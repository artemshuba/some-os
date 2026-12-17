/// A complete local placement. Many layers may sample the same image.
public struct Layer: BitwiseCopyable, Sendable {
    /// A parent within this grant. Roots share a global stacking order.
    public var parent: LayerID?

    /// Lower siblings and their subtrees are painted first.
    public var order: Int

    /// Top left corner in the parent's coordinates.
    public var position: Point

    /// Logical extent of the image.
    public var size: Size

    /// Local pivot in points.
    public var pivot = Point(0, 0)

    /// Applied around the pivot before placing the layer.
    public var transform = AffineTransform()

    /// Multiplies the opacity of each descendant independently.
    public var opacity: UInt8 = 255

    /// Optional local rectangle clipping the entire subtree.
    public var clip: Rect?

    /// A nil reference makes this a grouping layer.
    public var content: LayerID.Owner?

    public init(at position: Point, size: Size, order: Int = 0, content: LayerID.Owner? = nil) {
        self.position = position
        self.size = size
        self.order = order
        self.content = content
    }
}
