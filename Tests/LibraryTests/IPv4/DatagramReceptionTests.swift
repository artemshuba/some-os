import Testing

@testable import IPv4

/// Which datagrams the interface takes, and how it finds their data.
struct DatagramReceptionTests {
    private static let data = SamplePackets.data(13)

    private static func packet(
        from source: [UInt8] = SampleNetwork.peer, to destination: [UInt8] = SampleNetwork.host,
        options: [UInt8] = [], fragment: Int = 0, data: [UInt8] = data
    ) -> [UInt8] {
        SamplePackets.ipv4(
            SamplePackets.udp, from: source, to: destination, options: options, fragment: fragment,
            SamplePackets.udp(from: source, 4000, to: destination, 53, data))
    }

    /// A packet from the peer whose UDP bytes are given.
    private static func packet(udp: [UInt8]) -> [UInt8] {
        SamplePackets.ipv4(SamplePackets.udp, from: SampleNetwork.peer, to: SampleNetwork.host, udp)
    }

    private static func received(
        from source: [UInt8] = SampleNetwork.peer, to destination: [UInt8] = SampleNetwork.host, _ payload: Range<Int>
    ) -> Reception {
        .datagram(
            ReceivedDatagram(
                source: SampleNetwork.endpoint(source, 4000), destination: SampleNetwork.endpoint(destination, 53),
                payload: payload))
    }

    @Test func theDataIsFoundWithoutTheHeadersAndThePadding() throws {
        let bench = try InterfaceBench()
        let packet = Self.packet() + [UInt8](repeating: 0xaa, count: 5)

        #expect(bench.receive(packet) == Self.received(28..<41))
        #expect(Array(packet[28..<41]) == Self.data)
        #expect(bench.receive(Self.packet(data: [])) == Self.received(28..<28), "no data")
        #expect(bench.receive(Self.packet(options: [1, 1, 1, 0])) == Self.received(32..<45), "after options")
    }

    @Test func dataOfTheDatagramPastTheLengthInItsHeaderIsNotTheUsers() throws {
        let bench = try InterfaceBench()
        let udp = SamplePackets.udp(from: SampleNetwork.peer, 4000, to: SampleNetwork.host, 53, Self.data)

        #expect(bench.receive(Self.packet(udp: udp + [9, 9, 9])) == Self.received(28..<41))
    }

    @Test func aDatagramWithoutAChecksumIsTaken() throws {
        let bench = try InterfaceBench()
        var udp = SamplePackets.udp(from: SampleNetwork.peer, 4000, to: SampleNetwork.host, 53, Self.data)
        udp.replaceSubrange(6..<8, with: [0, 0])

        #expect(bench.receive(Self.packet(udp: udp)) == Self.received(28..<41))
    }

    @Test func aDatagramForAnotherPairOfHostsFailsItsChecksum() throws {
        let bench = try InterfaceBench()
        let udp = SamplePackets.udp(from: SampleNetwork.gateway, 4000, to: SampleNetwork.host, 53, Self.data)

        #expect(bench.receive(Self.packet(udp: udp)) == .dropped(.malformed(.badChecksum)))
    }

    @Test func aLengthThatContradictsThePacketIsRefused() throws {
        let bench = try InterfaceBench()

        #expect(bench.receive(Self.packet(udp: [1, 2, 3])) == .dropped(.malformed(.truncated)))
        #expect(
            bench.receive(Self.packet(udp: [0, 1, 0, 2, 0, 7, 0, 0])) == .dropped(.malformed(.invalidLength)))
        #expect(
            bench.receive(Self.packet(udp: [0, 1, 0, 2, 0, 9, 0, 0])) == .dropped(.malformed(.truncated)))
    }

    @Test(arguments: [SampleNetwork.subnetBroadcast, SampleNetwork.limitedBroadcast])
    func aBroadcastIsTaken(destination: [UInt8]) throws {
        let bench = try InterfaceBench()

        #expect(
            bench.receive(Self.packet(to: destination), groupAddressed: true)
                == Self.received(to: destination, 28..<41))
    }

    @Test func whatIsNotForTheHostIsDropped() throws {
        let bench = try InterfaceBench()

        #expect(bench.receive(Self.packet(to: [10, 0, 2, 16])) == .dropped(.notForThisHost))
        #expect(bench.receive(Self.packet(to: [224, 0, 0, 1]), groupAddressed: true) == .dropped(.notForThisHost))
        #expect(bench.receive(Self.packet(), groupAddressed: true) == .dropped(.groupFrameForOneHost))
    }

    @Test(arguments: [
        [0, 0, 0, 0], [127, 0, 0, 1], [224, 0, 0, 1], [255, 255, 255, 255], [10, 0, 2, 255], [10, 0, 2, 0],
        SampleNetwork.host,
    ])
    func aSourceThatIsNoOtherHostIsRefused(source: [UInt8]) throws {
        let bench = try InterfaceBench()

        #expect(bench.receive(Self.packet(from: source)) == .dropped(.invalidSource))
    }

    @Test func partsLongDatagramsAndOtherProtocolsAreDropped() throws {
        let bench = try InterfaceBench()
        let other = SamplePackets.ipv4(
            SamplePackets.tcp, from: SampleNetwork.peer, to: SampleNetwork.host, SamplePackets.data(20))

        #expect(bench.receive(Self.packet(fragment: 0x2000)) == .dropped(.fragment))
        #expect(bench.receive(Self.packet(fragment: 0x00b9)) == .dropped(.fragment))
        #expect(bench.receive(Self.packet(data: SamplePackets.data(1472))) == Self.received(28..<1500))
        #expect(bench.receive(Self.packet(data: SamplePackets.data(1473))) == .dropped(.oversized))
        #expect(bench.receive(other) == .dropped(.unsupportedProtocol))
    }
}
