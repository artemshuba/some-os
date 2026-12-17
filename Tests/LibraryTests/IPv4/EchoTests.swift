import IPv4
import Testing

/// How the interface answers ICMP Echo Requests.
struct EchoTests {
    private static func request(
        from source: [UInt8] = SampleNetwork.peer, to destination: [UInt8] = SampleNetwork.host,
        type: UInt8 = 8, code: UInt8 = 0, _ data: [UInt8] = [1, 2, 3]
    ) -> [UInt8] {
        SamplePackets.ipv4(
            SamplePackets.icmp, from: source, to: destination, SamplePackets.echo(type: type, code: code, data))
    }

    /// The ICMP message in a packet without options.
    private static func message(_ sent: InterfaceBench.Sent?) -> [UInt8] {
        Array((sent?.packet ?? []).dropFirst(20))
    }

    // 1472 bytes of data fill a frame.
    @Test(arguments: [0, 1, 56, 57, 1472])
    func theReplyBringsBackWhatTheRequestBrought(byteCount: Int) throws {
        let bench = try InterfaceBench()
        let data = SamplePackets.data(byteCount)
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)

        let reply = bench.reply(to: Self.request(data))

        #expect(reply?.destination == SampleNetwork.peerHardware)
        #expect(Self.message(reply) == SamplePackets.echo(type: 0, data))
        #expect(reply.map { Array($0.packet[12..<20]) } == SampleNetwork.host + SampleNetwork.peer)
        #expect(reply.map { SamplePackets.checksum(Array($0.packet[..<20])) } == [0, 0])
    }

    @Test func paddingIsNotPartOfTheReply() throws {
        let bench = try InterfaceBench()
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)

        let reply = bench.reply(to: Self.request([5]) + [UInt8](repeating: 0xaa, count: 17))

        #expect(Self.message(reply) == SamplePackets.echo(type: 0, [5]))
    }

    @Test func aReplyToAnUnknownNeighborWaitsForItsAddress() throws {
        let bench = try InterfaceBench()

        #expect(bench.receive(Self.request([5])) == .consumed)
        #expect(bench.drain().map(\.linkProtocol) == [.arp])
        #expect(bench.answer(SampleNetwork.peer, SampleNetwork.peerHardware) == .consumed)

        let packets = bench.drain()
        #expect(packets.count == 1)
        #expect(Self.message(packets.first) == SamplePackets.echo(type: 0, [5]))
    }

    @Test func aDistantHostIsAnsweredThroughTheGateway() throws {
        let bench = try InterfaceBench()
        bench.introduce(SampleNetwork.gateway, SampleNetwork.gatewayHardware)

        let reply = bench.reply(to: Self.request(from: SampleNetwork.distant))

        #expect(reply?.destination == SampleNetwork.gatewayHardware)
        #expect(reply.map { Array($0.packet[16..<20]) } == SampleNetwork.distant)
    }

    @Test func withoutAGatewayADistantHostGetsNoAnswer() throws {
        let bench = try InterfaceBench(hasGateway: false)

        #expect(bench.receive(Self.request(from: SampleNetwork.distant)) == .dropped(.noRoute))
        #expect(bench.drain().isEmpty)
    }

    @Test func otherMessagesAndRequestsToManyHostsStayUnanswered() throws {
        let bench = try InterfaceBench()
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)

        let others = [
            Self.request(type: 0), Self.request(type: 3), Self.request(code: 1),
            Self.request(to: SampleNetwork.subnetBroadcast), Self.request(to: SampleNetwork.limitedBroadcast),
        ]

        for packet in others {
            #expect(bench.receive(packet) == .dropped(.unsupportedMessage))
        }
    }

    @Test func aDamagedOrShortMessageIsRefused() throws {
        let bench = try InterfaceBench()
        var damaged = Self.request()
        damaged[damaged.count - 1] ^= 1
        let short = SamplePackets.ipv4(
            SamplePackets.icmp, from: SampleNetwork.peer, to: SampleNetwork.host, [8, 0, 0xf7, 0xff, 0, 0, 0])

        #expect(bench.receive(damaged) == .dropped(.malformed(.badChecksum)))
        #expect(bench.receive(short) == .dropped(.malformed(.truncated)))
    }
}
