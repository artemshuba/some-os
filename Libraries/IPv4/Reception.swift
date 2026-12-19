/// What became of a received packet.
public enum Reception: Equatable, Sendable {
    /// The packet asked for an answer, which is in the output buffer.
    case reply(Transmission)

    /// The packet brought a datagram for a user of the interface.
    case datagram(ReceivedDatagram)

    /// The packet brought a TCP segment, for whoever keeps the connections.
    case segment(ReceivedSegment)

    /// The interface took what the packet said, or holds the answer until it can be sent.
    case consumed

    /// The packet changed nothing.
    case dropped(DropReason)
}
