/// A segment that a table left in the output, and where it goes.
public struct OutgoingSegment: Equatable, Sendable {
    /// The address of the peer.
    public let remoteAddress: UInt32

    /// The length of the segment, from the start of the output.
    public let byteCount: Int
}
