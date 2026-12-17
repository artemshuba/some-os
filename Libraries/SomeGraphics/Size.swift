/// Logical extents. A nonpositive extent makes a shape empty.
public struct Size: BitwiseCopyable, Equatable, Sendable {
    /// Horizontal extent.
    public let width: Float

    /// Vertical extent.
    public let height: Float

    public init(_ width: Float, _ height: Float) {
        self.width = width
        self.height = height
    }
}
