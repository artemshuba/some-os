/// Why a datagram cannot be sent.
public enum SendRefusal: Equatable, Sendable {
    /// The data does not fit in one packet: more than ``IPv4Interface/maximumDatagramByteCount``.
    case tooLong

    /// The destination is not another host, or no gateway leads to it.
    case noRoute

    /// Too many datagrams wait for other neighbors' Ethernet addresses. Try again after the next
    /// transmission.
    case noRoom
}
