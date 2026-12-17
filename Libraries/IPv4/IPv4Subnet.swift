/// The addresses a link's hosts share a prefix of.
struct IPv4Subnet: Equatable, Sendable, BitwiseCopyable {
    /// The longest prefix that leaves room for a network number and a broadcast address. On a longer
    /// one every address is a host's (RFC 3021, 2.1).
    private static let longestPrefixWithBroadcast = 30

    /// The bits of an address that are the same for the whole subnet.
    private let mask: UInt32

    /// Those bits' values, the rest zero.
    private let network: UInt32

    /// Whether the first and the last address are the network's number and its broadcast.
    private let hasBroadcast: Bool

    /// The subnet's broadcast address, or nil when it has none.
    var broadcast: IPv4Address? {
        hasBroadcast ? IPv4Address(rawValue: network | ~mask) : nil
    }

    /// The subnet of `address`, or nil unless the prefix has from 1 to 32 bits.
    init?(containing address: IPv4Address, prefixLength: Int) {
        guard prefixLength >= 1, prefixLength <= UInt32.bitWidth else {
            return nil
        }

        mask = UInt32.max << (UInt32.bitWidth - prefixLength)
        network = address.rawValue & mask
        hasBroadcast = prefixLength <= Self.longestPrefixWithBroadcast
    }

    /// Whether `address` is in the subnet.
    func contains(_ address: IPv4Address) -> Bool {
        address.rawValue & mask == network
    }

    /// Whether `address` is one host's in the subnet.
    func containsHost(_ address: IPv4Address) -> Bool {
        guard contains(address), address.isHost else {
            return false
        }

        return !hasBroadcast || (address.rawValue != network && address != broadcast)
    }
}
