import IPv4
import Testing

/// What bytes that are wrong in every way do to the interface: nothing.
struct DamagedPacketTests {
    private static let echo = SamplePackets.ipv4(
        SamplePackets.icmp, from: SampleNetwork.peer, to: SampleNetwork.host,
        SamplePackets.echo(SamplePackets.data(9)))

    private static let datagram = SamplePackets.ipv4(
        SamplePackets.udp, from: SampleNetwork.peer, to: SampleNetwork.host,
        SamplePackets.udp(from: SampleNetwork.peer, 4000, to: SampleNetwork.host, 53, SamplePackets.data(9)))

    private static func isDropped(_ reception: Reception) -> Bool {
        if case .dropped = reception { true } else { false }
    }

    @Test(arguments: [echo, datagram])
    func aPacketCutShortAnywhereIsDropped(packet: [UInt8]) throws {
        let bench = try InterfaceBench()
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)

        #expect(!Self.isDropped(bench.receive(packet)), "the whole packet is sound")

        for count in 0..<packet.count {
            let reception = bench.receive(Array(packet.prefix(count)))
            #expect(reception == .dropped(.malformed(.truncated)), "\(count) bytes")
        }
    }

    @Test(arguments: [echo, datagram])
    func aPacketWithAnyBitWrongIsDropped(packet: [UInt8]) throws {
        let bench = try InterfaceBench()
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)

        for bit in 0..<packet.count * 8 {
            var damaged = packet
            damaged[bit / 8] ^= 1 << (bit % 8)
            #expect(Self.isDropped(bench.receive(damaged)), "bit \(bit)")
        }
    }

    @Test func randomPacketsNeitherStopTheInterfaceNorFillIt() throws {
        let bench = try InterfaceBench(limits: InterfaceLimits(neighborCount: 3, heldDatagramCount: 2))
        var random = RandomBytes(seed: 0x5eed)

        for round in 0..<20_000 {
            // Most rounds damage a sound packet, so that the bytes get past the first checks.
            var packet: [UInt8]
            let linkProtocol: LinkProtocol

            switch round % 4 {
            case 0:
                packet = random.bytes(random.next(below: 80))
                linkProtocol = round % 8 == 0 ? .arp : .ipv4
            case 1:
                let host: [UInt8] = [10, 0, 2, UInt8(random.next(below: 256))]
                packet = SamplePackets.arp(
                    operation: 1 + random.next(below: 2), from: [2, 0, 0, 0, 2, host[3]], host,
                    to: SampleNetwork.noStation, SampleNetwork.host)
                linkProtocol = .arp
            default:
                let source: [UInt8] = [10, 0, 2, UInt8(random.next(below: 256))]
                let body = random.bytes(random.next(below: 60))
                let transport = round % 4 == 2 ? SamplePackets.icmp : SamplePackets.udp
                let message = transport == SamplePackets.icmp && round % 8 == 2 ? SamplePackets.echo(body) : body
                packet = SamplePackets.ipv4(transport, from: source, to: SampleNetwork.host, message)
                linkProtocol = .ipv4
            }

            _ = bench.receive(packet, as: linkProtocol, groupAddressed: random.next(below: 8) == 0)
            #expect(bench.drain().count <= 2 * 2, "at most each held packet and a request for each")
            bench.wait(nanoseconds: UInt64(random.next(below: 400_000_000)))
        }

        // After all that, the interface still answers.
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)
        #expect(bench.reply(to: Self.echo)?.destination == SampleNetwork.peerHardware)
    }
}
