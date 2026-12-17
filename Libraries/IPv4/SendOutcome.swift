/// What became of a datagram to send.
public enum SendOutcome: Equatable, Sendable {
    /// The packet is in the output buffer.
    case transmit(Transmission)

    /// The interface keeps a copy until it knows the neighbor's Ethernet address.
    /// ``IPv4Interface/nextTransmission(into:now:)`` gives the request for it, and later the packet.
    case held

    /// The datagram was refused, and nothing changed.
    case refused(SendRefusal)
}
