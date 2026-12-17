import IPv4

/// The hosts of the tests' network, 10.0.2.0/24, as the bytes a packet holds.
enum SampleNetwork {
    /// The interface under test.
    static let host: [UInt8] = [10, 0, 2, 15]
    static let hostHardware: [UInt8] = [0x52, 0x54, 0x00, 0x12, 0x34, 0x56]

    /// Another host of the link.
    static let peer: [UInt8] = [10, 0, 2, 7]
    static let peerHardware: [UInt8] = [0x02, 0x00, 0x00, 0x00, 0x00, 0x07]

    /// The router, and a host behind it.
    static let gateway: [UInt8] = [10, 0, 2, 2]
    static let gatewayHardware: [UInt8] = [0x02, 0x00, 0x00, 0x00, 0x00, 0x02]
    static let distant: [UInt8] = [192, 0, 2, 99]

    /// The addresses of all hosts and of all stations.
    static let subnetBroadcast: [UInt8] = [10, 0, 2, 255]
    static let limitedBroadcast: [UInt8] = [255, 255, 255, 255]
    static let everyStation = [UInt8](repeating: 0xff, count: 6)
    static let noStation = [UInt8](repeating: 0, count: 6)

    /// The library's address for these bytes.
    static func address(_ bytes: [UInt8]) -> IPv4Address {
        IPv4Address(bytes[0], bytes[1], bytes[2], bytes[3])
    }

    /// The library's Ethernet address for these bytes.
    static func hardware(_ bytes: [UInt8]) -> HardwareAddress {
        HardwareAddress(in: bytes.span)
    }

    /// The library's endpoint for this host and port.
    static func endpoint(_ bytes: [UInt8], _ port: UInt16) -> UDPEndpoint {
        UDPEndpoint(address: address(bytes), port: port)
    }
}
