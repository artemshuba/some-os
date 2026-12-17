import IPv4
import Testing

/// How the interface answers ARP requests and what it believes of the packets.
struct AddressAnsweringTests {
    private static func request(from address: [UInt8], _ hardware: [UInt8], for target: [UInt8]) -> [UInt8] {
        SamplePackets.arp(operation: 1, from: hardware, address, to: SampleNetwork.noStation, target)
    }

    private static let peerRequest = request(
        from: SampleNetwork.peer, SampleNetwork.peerHardware, for: SampleNetwork.host)

    @Test func aRequestForTheHostIsAnsweredToTheSenderAlone() throws {
        let bench = try InterfaceBench()
        let padding = [UInt8](repeating: 0x5a, count: 18)

        let reply = bench.reply(to: Self.peerRequest + padding, as: .arp)

        #expect(reply?.destination == SampleNetwork.peerHardware)
        #expect(reply?.linkProtocol == .arp)
        #expect(
            reply?.packet
                == SamplePackets.arp(
                    operation: 2, from: SampleNetwork.hostHardware, SampleNetwork.host,
                    to: SampleNetwork.peerHardware, SampleNetwork.peer))
    }

    @Test func aRequestTeachesWhereTheSenderIs() throws {
        let bench = try InterfaceBench()
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)

        guard case .transmit(let transmission) = bench.send([1], to: SampleNetwork.peer) else {
            Issue.record("a datagram to a known neighbor goes at once")
            return
        }

        #expect(bench.sent(transmission).destination == SampleNetwork.peerHardware)
    }

    @Test func aProbeIsAnsweredButTeachesNothing() throws {
        let bench = try InterfaceBench()
        let probe = Self.request(from: [0, 0, 0, 0], SampleNetwork.peerHardware, for: SampleNetwork.host)

        #expect(bench.reply(to: probe, as: .arp)?.destination == SampleNetwork.peerHardware)
        #expect(bench.send([1], to: SampleNetwork.peer) == .held)
    }

    @Test func whatIsSaidToOthersOnlyRefreshesAKnownNeighbor() throws {
        let bench = try InterfaceBench()
        let moved: [UInt8] = [2, 0, 0, 0, 0, 0x77]
        let announcement = Self.request(from: SampleNetwork.peer, moved, for: SampleNetwork.peer)

        #expect(bench.receive(announcement, as: .arp, groupAddressed: true) == .dropped(.notForThisHost))
        #expect(bench.send([1], to: SampleNetwork.peer) == .held, "an unknown neighbor stays unknown")

        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)
        #expect(bench.receive(announcement, as: .arp, groupAddressed: true) == .consumed)

        guard case .transmit(let transmission) = bench.send([1], to: SampleNetwork.peer) else {
            Issue.record("the neighbor is known")
            return
        }
        #expect(bench.sent(transmission).destination == moved)
    }

    @Test func anExpiredNeighborNeedsANewExchange() throws {
        let bench = try InterfaceBench(limits: InterfaceLimits(neighborLifetimeNanoseconds: 10))
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)
        bench.wait(nanoseconds: 10)

        #expect(bench.answer(SampleNetwork.peer, SampleNetwork.peerHardware) == .dropped(.unsolicitedReply))
        #expect(bench.send([1], to: SampleNetwork.peer) == .held)
        #expect(bench.drain().map(\.linkProtocol) == [.arp])
        #expect(bench.answer(SampleNetwork.peer, SampleNetwork.peerHardware) == .consumed)
        #expect(bench.drain().map(\.linkProtocol) == [.ipv4])
    }

    @Test func aReplyNobodyAskedForTeachesNothing() throws {
        let bench = try InterfaceBench()

        #expect(bench.answer(SampleNetwork.peer, SampleNetwork.peerHardware) == .dropped(.unsolicitedReply))
        #expect(bench.send([1], to: SampleNetwork.peer) == .held)
    }

    @Test func anotherStationWithTheHostsAddressIsAConflict() throws {
        let bench = try InterfaceBench()
        let claim = Self.request(from: SampleNetwork.host, SampleNetwork.peerHardware, for: SampleNetwork.host)
        let echo = Self.request(from: SampleNetwork.host, SampleNetwork.hostHardware, for: SampleNetwork.peer)

        #expect(bench.receive(claim, as: .arp) == .dropped(.addressConflict))
        #expect(bench.receive(echo, as: .arp) == .dropped(.invalidSource), "the host's own packet")
    }

    @Test func aPacketForAnotherKindOfAddressIsRefused() throws {
        let bench = try InterfaceBench()

        for offset in 0..<8 {
            var packet = Self.peerRequest
            packet[offset] ^= 0x40
            #expect(bench.receive(packet, as: .arp) == .dropped(.malformed(.unsupportedFormat)), "byte \(offset)")
        }

        for count in 0..<Self.peerRequest.count {
            let packet = Array(Self.peerRequest.prefix(count))
            #expect(bench.receive(packet, as: .arp) == .dropped(.malformed(.truncated)), "\(count) bytes")
        }
    }

    @Test(arguments: [SampleNetwork.everyStation, SampleNetwork.noStation, [0x01, 0, 0x5e, 0, 0, 1]])
    func aSenderThatIsNoStationIsRefused(hardware: [UInt8]) throws {
        let bench = try InterfaceBench()
        let packet = Self.request(from: SampleNetwork.peer, hardware, for: SampleNetwork.host)

        #expect(bench.receive(packet, as: .arp) == .dropped(.malformed(.invalidHardwareAddress)))
    }
}
