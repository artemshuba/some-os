/// An IPv4 address.
public struct IPv4Address: Equatable, Sendable, BitwiseCopyable {
    /// The first byte of the addresses a host uses to reach itself (RFC 1122, 3.2.1.3 (g)).
    private static let loopbackNetwork: UInt8 = 127

    /// The first bytes a host's address may have. Zero is this network, 224 and up are groups,
    /// reserved addresses and the limited broadcast (RFC 1122, 3.2.1.3).
    private static var hostNetworks: ClosedRange<UInt8> { 1...223 }

    /// The address of every host on the link, all ones (RFC 1122, 3.2.1.3 (c)).
    public static var limitedBroadcast: IPv4Address { IPv4Address(rawValue: .max) }

    /// The address as a number, its first byte the most significant.
    public let rawValue: UInt32

    /// Whether the address can be one host's on a network: no group, broadcast to all, loopback or
    /// reserved address. A subnet's own broadcast address is not told apart here.
    public var isHost: Bool {
        let network = UInt8(truncatingIfNeeded: rawValue >> 24)
        return Self.hostNetworks.contains(network) && network != Self.loopbackNetwork
    }

    /// The address with this number.
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    /// The address written `first.second.third.fourth`.
    public init(_ first: UInt8, _ second: UInt8, _ third: UInt8, _ fourth: UInt8) {
        rawValue = UInt32(first) << 24 | UInt32(second) << 16 | UInt32(third) << 8 | UInt32(fourth)
    }
}
