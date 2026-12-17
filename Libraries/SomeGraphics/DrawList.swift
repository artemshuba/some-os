/// Immutable local drawing commands. All geometry, masks and state are owned by the list.
public struct DrawList {
    /// A shape together with its resolved device clip and mapping back to local paint space.
    struct Command {
        /// Geometry with owned resources.
        let shape: Shape

        /// Local color evaluated after coverage.
        let paint: Paint

        /// Mapping from device sample centers to local coordinates.
        let inverse: AffineTransform

        /// Frozen device-space clip. A reflection can reverse a shape's included edge.
        let clip: Rect

        /// Conservative scan extent only, except for aligned fills and path spans.
        let bounds: Rect
    }

    /// The interior test for a command. Outlines and aligned rectangles are already in device space.
    enum Shape {
        case aligned
        case rounded(Rect, Float)
        case path(Outline)
        case mask(Point, Int, Int, [UInt8])
    }

    /// Replay order is painter's order.
    let commands: [Command]
}
