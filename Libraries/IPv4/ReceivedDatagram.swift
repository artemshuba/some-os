/// A UDP datagram that came for this host. Its data stays in the packet it came in.
public struct ReceivedDatagram: Equatable, Sendable {
    /// Who sent it, and whom an answer goes to.
    public let source: UDPEndpoint

    /// Whom it was for: this host, or a broadcast address.
    public let destination: UDPEndpoint

    /// Where the data lies in the bytes given to ``IPv4Interface/receive(_:as:groupAddressed:into:now:)``.
    public let payload: Range<Int>
}
