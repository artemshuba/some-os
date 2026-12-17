/// A refused drawing. Recording failures invalidate the whole list.
public enum GraphicsError: Error, Equatable {
    /// The dimensions, pitch or accessible bytes cannot hold all visible samples.
    case invalidLayout
    /// Geometry is nonfinite, out of range or singular.
    case invalidGeometry
    /// A transformed clip must still have axis-aligned edges.
    case unsupportedClip
    /// Save and restore must balance.
    case unbalancedState
    /// A path has an open or missing subpath.
    case invalidPath
    /// Start a smaller drawing or use fewer subdivisions.
    case limitExceeded
}
