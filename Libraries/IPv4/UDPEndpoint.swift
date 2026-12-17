/// One end of an exchange of UDP datagrams: a host and a port on it.
public struct UDPEndpoint: Equatable, Sendable, BitwiseCopyable {
    /// The host.
    public let address: IPv4Address

    /// The port. Zero, as a sender's, says that no answer is expected (RFC 768, "Fields").
    public let port: UInt16

    /// The end at `port` of the host at `address`.
    public init(address: IPv4Address, port: UInt16) {
        self.address = address
        self.port = port
    }
}
