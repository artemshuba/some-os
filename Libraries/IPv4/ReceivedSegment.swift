/// A TCP segment that came for this host alone, its checksum verified. Its bytes stay in the packet
/// they came in.
public struct ReceivedSegment: Equatable, Sendable {
    /// The host that sent it. Its port is in the segment.
    public let source: IPv4Address

    /// Where the segment lies in the bytes given to ``IPv4Interface/receive(_:as:groupAddressed:into:now:)``.
    public let bytes: Range<Int>
}
