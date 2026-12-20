import IPv4
import Testing

/// How the interface carries TCP segments, which another library makes and reads.
struct SegmentTests {
    private static let second: UInt64 = 1_000_000_000
    private static let peer = SampleNetwork.peer
    private static let host = SampleNetwork.host

    private static func packet(
        from source: [UInt8] = peer, to destination: [UInt8] = host, _ segment: [UInt8]? = nil
    ) -> [UInt8] {
        SamplePackets.ipv4(
            SamplePackets.tcp, from: source, to: destination,
            segment ?? SamplePackets.segment(from: source, to: destination, [1, 2, 3]))
    }

    /// The request for a neighbor's address, as every station gets it.
    private static func request(for address: [UInt8]) -> InterfaceBench.Sent {
        InterfaceBench.Sent(
            destination: SampleNetwork.everyStation, linkProtocol: .arp,
            packet: SamplePackets.arp(
                operation: 1, from: SampleNetwork.hostHardware, host, to: SampleNetwork.noStation, address))
    }

    // MARK: - Receiving

    @Test func aSegmentIsFoundWithoutTheHeaderAndThePadding() throws {
        let bench = try InterfaceBench()

        guard case .segment(let segment) = bench.receive(Self.packet() + [0xaa, 0xaa]) else {
            Issue.record("no segment was found")
            return
        }

        #expect(segment.source == SampleNetwork.address(Self.peer))
        #expect(segment.bytes == 20..<43)
    }

    @Test func aSegmentWithAWrongByteIsDropped() throws {
        let bench = try InterfaceBench()
        let segment = SamplePackets.segment(from: Self.peer, to: Self.host, [1, 2, 3])

        for index in segment.indices {
            var damaged = segment
            damaged[index] ^= 0x10
            #expect(bench.receive(Self.packet(damaged)) == .dropped(.malformed(.badChecksum)), "byte \(index)")
        }

        let another = SamplePackets.segment(from: SampleNetwork.gateway, to: Self.host, [1, 2, 3])
        #expect(bench.receive(Self.packet(another)) == .dropped(.malformed(.badChecksum)), "of another pair")
        #expect(bench.receive(Self.packet([UInt8](segment.prefix(19)))) == .dropped(.malformed(.truncated)))
    }

    @Test(arguments: [SampleNetwork.subnetBroadcast, SampleNetwork.limitedBroadcast])
    func aSegmentForManyHostsIsDropped(destination: [UInt8]) throws {
        let bench = try InterfaceBench()

        #expect(bench.receive(Self.packet(to: destination), groupAddressed: true) == .dropped(.groupSegment))
    }

    @Test func aSegmentWithNoWayBackIsDropped() throws {
        let bench = try InterfaceBench(hasGateway: false)

        #expect(bench.receive(Self.packet(from: SampleNetwork.distant)) == .dropped(.noRoute))
    }

    // MARK: - Sending

    @Test(arguments: [0, 1, 1460])
    func aSegmentToAKnownNeighborGetsItsChecksum(byteCount: Int) throws {
        let bench = try InterfaceBench()
        let whole = SamplePackets.segment(from: Self.host, to: Self.peer, SamplePackets.data(byteCount))
        var blank = whole
        blank.replaceSubrange(16..<18, with: [0, 0])
        bench.introduce(Self.peer, SampleNetwork.peerHardware)

        #expect(bench.prepareRoute(to: Self.peer) == .ready)
        let sent = try #require(bench.sendSegment(blank, to: Self.peer))
        #expect(sent.destination == SampleNetwork.peerHardware)
        #expect(sent.linkProtocol == .ipv4)
        #expect(sent.packet[9] == SamplePackets.tcp)
        #expect(Array(sent.packet.dropFirst(20)) == whole)
        #expect(bench.drain().isEmpty)
    }

    @Test func aSegmentNeverWaitsForANeighbor() throws {
        let bench = try InterfaceBench()
        let segment = SamplePackets.segment(from: Self.host, to: Self.peer)

        #expect(bench.sendSegment(segment, to: Self.peer) == nil)
        #expect(bench.drain().isEmpty, "a lost segment asks for nobody")

        #expect(bench.prepareRoute(to: Self.peer) == .resolving)
        #expect(bench.prepareRoute(to: Self.peer) == .resolving)
        #expect(bench.drain() == [Self.request(for: Self.peer)], "one request for both")
        #expect(!bench.takeRouteChange())
        #expect(bench.answer(Self.peer, SampleNetwork.peerHardware) == .consumed)
        #expect(bench.takeRouteChange())
        #expect(!bench.takeRouteChange(), "each change is told once")
        #expect(bench.drain().isEmpty, "nothing was held")
        #expect(bench.prepareRoute(to: Self.peer) == .ready)
    }

    @Test func aNeighborThatDoesNotAnswerIsAbsentForASecond() throws {
        let bench = try InterfaceBench()

        #expect(bench.prepareRoute(to: Self.peer) == .resolving)

        for _ in 0..<3 {
            #expect(bench.drain() == [Self.request(for: Self.peer)])
            #expect(bench.prepareRoute(to: Self.peer) == .resolving)
            bench.wait(nanoseconds: Self.second)
        }

        #expect(bench.drain().isEmpty)
        #expect(bench.takeRouteChange())
        #expect(bench.unansweredDatagramCount == 0)
        #expect(bench.nanosecondsToDeadline == nil)
        #expect(bench.prepareRoute(to: Self.peer) == .unreachable)
        bench.wait(nanoseconds: Self.second - 1)
        #expect(bench.prepareRoute(to: Self.peer) == .unreachable)
        bench.wait(nanoseconds: 1)
        #expect(bench.prepareRoute(to: Self.peer) == .resolving)
        #expect(bench.drain() == [Self.request(for: Self.peer)])
    }

    @Test func aNeighborInDoubtIsAskedForAgain() throws {
        let bench = try InterfaceBench()
        bench.introduce(SampleNetwork.gateway, SampleNetwork.gatewayHardware)
        bench.doubtRoute(to: Self.peer)

        #expect(bench.prepareRoute(to: SampleNetwork.distant) == .ready)
        bench.doubtRoute(to: SampleNetwork.distant)
        #expect(bench.prepareRoute(to: SampleNetwork.distant) == .resolving)
        #expect(bench.drain() == [Self.request(for: SampleNetwork.gateway)])
    }

    @Test func questionsForSegmentsLeaveRoomForThoseOfDatagrams() throws {
        // Two places to hold a datagram and one known neighbor leave one place.
        let bench = try InterfaceBench(limits: InterfaceLimits(neighborCount: 4, heldDatagramCount: 2))
        bench.introduce(Self.peer, SampleNetwork.peerHardware)

        #expect(bench.prepareRoute(to: [10, 0, 2, 101]) == .resolving)
        #expect(bench.prepareRoute(to: [10, 0, 2, 102]) == .unreachable)
        #expect(bench.send([1], to: [10, 0, 2, 103]) == .held)
        #expect(bench.send([2], to: [10, 0, 2, 104]) == .held)
        #expect(bench.drain().count == 3)
        #expect(bench.prepareRoute(to: Self.peer) == .ready)

        // A host that asks still finds a place, though every other one is asked for.
        bench.introduce([10, 0, 2, 105], [2, 0, 0, 0, 1, 105])
        #expect(bench.prepareRoute(to: [10, 0, 2, 105]) == .ready)
    }

    @Test func aHostWithNoWayToItIsUnreachable() throws {
        let bench = try InterfaceBench(hasGateway: false)

        #expect(bench.prepareRoute(to: SampleNetwork.distant) == .unreachable)
        #expect(bench.prepareRoute(to: SampleNetwork.subnetBroadcast) == .unreachable)
        #expect(bench.drain().isEmpty)
    }
}
