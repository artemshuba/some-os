import Testing

@testable import IPv4

struct IPv4SubnetTests {
    private static let host = IPv4Address(10, 0, 2, 15)
    private static let hardware = HardwareAddress(0x52, 0x54, 0, 0x12, 0x34, 0x56)

    private static func configuration(
        hardware: HardwareAddress = hardware, address: IPv4Address = host, prefixLength: Int = 24,
        gateway: IPv4Address? = nil
    ) -> InterfaceConfiguration? {
        InterfaceConfiguration(
            hardwareAddress: hardware, address: address, prefixLength: prefixLength, gateway: gateway)
    }

    @Test func theFirstAndTheLastAddressAreNoHosts() throws {
        let subnet = try #require(IPv4Subnet(containing: Self.host, prefixLength: 24))

        #expect(subnet.broadcast == IPv4Address(10, 0, 2, 255))
        #expect(!subnet.containsHost(IPv4Address(10, 0, 2, 0)))
        #expect(!subnet.containsHost(IPv4Address(10, 0, 2, 255)))
        #expect(subnet.containsHost(IPv4Address(10, 0, 2, 1)))
        #expect(subnet.containsHost(IPv4Address(10, 0, 2, 254)))
        #expect(!subnet.contains(IPv4Address(10, 0, 3, 1)))
    }

    @Test func bothAddressesOfAPointToPointLinkAreHosts() throws {
        let subnet = try #require(IPv4Subnet(containing: Self.host, prefixLength: 31))

        #expect(subnet.broadcast == nil)
        #expect(subnet.containsHost(IPv4Address(10, 0, 2, 14)))
        #expect(subnet.containsHost(IPv4Address(10, 0, 2, 15)))
        #expect(!subnet.contains(IPv4Address(10, 0, 2, 16)))
    }

    @Test(arguments: [-1, 0, 33])
    func noOtherPrefixMakesASubnet(prefixLength: Int) {
        #expect(IPv4Subnet(containing: Self.host, prefixLength: prefixLength) == nil)
    }

    @Test(arguments: [
        (IPv4Address(0, 0, 0, 0), false), (IPv4Address(0, 1, 2, 3), false), (IPv4Address(1, 0, 0, 1), true),
        (IPv4Address(127, 0, 0, 1), false), (IPv4Address(223, 1, 1, 1), true), (IPv4Address(224, 0, 0, 1), false),
        (IPv4Address(240, 0, 0, 1), false), (IPv4Address.limitedBroadcast, false),
    ])
    func onlyAddressesOfOneHostAreHosts(address: IPv4Address, isHost: Bool) {
        #expect(address.isHost == isHost)
    }

    @Test func aConfigurationNamesOneStationOneHostAndAnotherHostAsItsGateway() {
        #expect(Self.configuration(gateway: IPv4Address(10, 0, 2, 2)) != nil)
        #expect(Self.configuration(hardware: .broadcast) == nil)
        #expect(Self.configuration(hardware: HardwareAddress(0, 0, 0, 0, 0, 0)) == nil)
        #expect(Self.configuration(address: IPv4Address(10, 0, 2, 255)) == nil)
        #expect(Self.configuration(address: IPv4Address(224, 0, 0, 5)) == nil)
        #expect(Self.configuration(gateway: Self.host) == nil, "the host itself")
        #expect(Self.configuration(gateway: IPv4Address(10, 0, 3, 2)) == nil, "outside the subnet")
    }

    @Test func limitsLeaveRoomForMoreNeighborsThanAreAskedFor() {
        #expect(InterfaceLimits() != nil)
        #expect(InterfaceLimits(neighborCount: 5, heldDatagramCount: 4) != nil)
        #expect(InterfaceLimits(neighborCount: 4, heldDatagramCount: 4) == nil)
        #expect(InterfaceLimits(heldDatagramCount: 0) == nil)
        #expect(InterfaceLimits(requestCount: 0) == nil)
        #expect(InterfaceLimits(neighborLifetimeNanoseconds: 0) == nil)
        #expect(InterfaceLimits(requestIntervalNanoseconds: 0) == nil)
    }
}
