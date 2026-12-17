/// What an Ethernet frame carries, by the type in its header, where it lies in network order.
public enum LinkProtocol: UInt16, Equatable, Sendable, BitwiseCopyable {
    /// An IPv4 datagram (RFC 894).
    case ipv4 = 0x0800

    /// An ARP packet (RFC 826, "Definitions"; IANA, "IEEE 802 Numbers").
    case arp = 0x0806
}
