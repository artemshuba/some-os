/// Why a received packet was dropped. None of these is an error of the interface: the network may
/// bring anything.
public enum DropReason: Equatable, Sendable {
    /// The bytes are no packet of their protocol.
    case malformed(PacketError)

    /// The packet is for another host, or for a group this one is not in.
    case notForThisHost

    /// The frame was for many stations and the datagram in it for one host (RFC 1122, 3.3.6).
    case groupFrameForOneHost

    /// The sender's address is one no other host may send from (RFC 1122, 3.2.1.3).
    case invalidSource

    /// Another station says that this interface's IPv4 address is its own (RFC 5227, 2.4).
    case addressConflict

    /// The ARP reply names a station this interface has not asked for and does not know.
    case unsolicitedReply

    /// The datagram is a part of a larger one. Parts are not put together.
    case fragment

    /// The datagram is longer than a frame may carry.
    case oversized

    /// The TCP segment is for many hosts, and a connection has two ends (RFC 9293, MUST-57).
    case groupSegment

    /// The datagram carries neither ICMP, TCP nor UDP.
    case unsupportedProtocol

    /// The ICMP message is no Echo Request for this host alone.
    case unsupportedMessage

    /// The answer has no way to the sender: it is outside the subnet, and there is no gateway.
    case noRoute

    /// The answer has to wait for the neighbor's Ethernet address, and every place to wait is taken.
    case noRoom
}
