/// What tells a connection of this host from every other: its peer, and the port here.
struct ConnectionKey: Equatable {
    /// What a number made from a key is for. Numbers for one use say nothing about those for another.
    enum Purpose: UInt64 {
        /// To find the connection.
        case lookup = 1

        /// To begin its sequence, which the peer sees.
        case initialSequence = 2
    }

    let remote: Endpoint
    let localPort: UInt16

    /// The number `secret` makes of this key and the address of this host.
    func hash(with secret: HashKey, localAddress: UInt32, for purpose: Purpose) -> UInt64 {
        let addresses = UInt64(localAddress) << 32 | UInt64(remote.address)
        let ports = UInt64(remote.port) << 16 | UInt64(localPort)

        return secret.hash(addresses, purpose.rawValue << 32 | ports)
    }
}
