/// What a connection made of a segment.
public enum SegmentOutcome: Equatable, Sendable {
    /// The connection took the segment, or what was new in it.
    case accepted

    /// The segment changed nothing. The connection may still have an acknowledgment to send for it.
    case dropped

    /// The segment does not fit the connection, and this reset goes back to its sender.
    case refused(SegmentHeader)
}
