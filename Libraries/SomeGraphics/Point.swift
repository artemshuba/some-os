/// A position in logical or device coordinates, with positive y down.
public struct Point: BitwiseCopyable, Equatable, Sendable {
    /// Largest accepted coordinate, keeping subpixel centers exactly representable.
    static let limit: Float = 65_536

    /// Horizontal coordinate.
    public let x: Float

    /// Vertical coordinate.
    public let y: Float

    /// Rejects infinities and NaNs as well as coordinates outside the drawing range.
    var isValid: Bool { abs(x) <= Self.limit && abs(y) <= Self.limit }

    public init(_ x: Float, _ y: Float) {
        self.x = x
        self.y = y
    }
}
