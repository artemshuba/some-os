/// One end of a connection: an IPv4 address, its first byte highest, and a port.
public struct Endpoint: Equatable, Sendable {
    /// The address.
    public let address: UInt32

    /// The port.
    public let port: UInt16

    /// The end at `port` of `address`.
    public init(address: UInt32, port: UInt16) {
        self.address = address
        self.port = port
    }
}
