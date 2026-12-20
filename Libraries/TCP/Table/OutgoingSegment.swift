/// A segment that a table left in the output, and where it goes.
public struct OutgoingSegment: Equatable, Sendable {
    /// The address of the peer.
    public let remoteAddress: UInt32

    /// The length of the segment, from the start of the output.
    public let byteCount: Int

    /// Whether the peer has left several segments in a row unanswered, so that the way to it should be
    /// looked for again (RFC 9293, MUST-20). Each wait says so once.
    public let doubtsRoute: Bool
}
