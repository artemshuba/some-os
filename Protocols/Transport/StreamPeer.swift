import someOS

/// The other end of a stream: its IPv4 address and its port.
public struct StreamPeer: Equatable, Transferable, BitwiseCopyable {
    /// The address, its first byte highest.
    public let address: UInt32

    public let port: UInt16

    public init(address: UInt32, port: UInt16) {
        self.address = address
        self.port = port
    }
}
