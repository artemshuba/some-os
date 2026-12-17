/// A translation, independent of the current origin.
public struct Vector {
    /// Horizontal displacement.
    public let dx: Float

    /// Vertical displacement.
    public let dy: Float

    public init(_ dx: Float, _ dy: Float) {
        self.dx = dx
        self.dy = dy
    }
}
