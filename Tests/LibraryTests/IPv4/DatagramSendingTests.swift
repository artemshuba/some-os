import IPv4
import Testing

/// How the interface sends datagrams, and finds its neighbors to do it.
struct DatagramSendingTests {
    /// The time between two requests and the life of an address, by default.
    private static let second: UInt64 = 1_000_000_000
    private static let minute = 60 * second

    /// The request for a neighbor's address, as every station gets it.
    private static func request(for address: [UInt8]) -> InterfaceBench.Sent {
        InterfaceBench.Sent(
            destination: SampleNetwork.everyStation, linkProtocol: .arp,
            packet: SamplePackets.arp(
                operation: 1, from: SampleNetwork.hostHardware, SampleNetwork.host, to: SampleNetwork.noStation,
                address))
    }

    /// The UDP bytes of a packet from the host to `destination` with `data`.
    private static func udp(to destination: [UInt8], _ data: [UInt8]) -> [UInt8] {
        SamplePackets.udp(from: SampleNetwork.host, 7, to: destination, 9, data)
    }

    private static func udp(_ sent: InterfaceBench.Sent?) -> [UInt8] {
        Array((sent?.packet ?? []).dropFirst(20))
    }

    @Test(arguments: [0, 1, 18, 1472])
    func aDatagramToAKnownNeighborGoesAtOnce(byteCount: Int) throws {
        let bench = try InterfaceBench()
        let data = SamplePackets.data(byteCount)
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)

        guard case .transmit(let transmission) = bench.send(data, to: SampleNetwork.peer) else {
            Issue.record("the neighbor is known")
            return
        }

        let sent = bench.sent(transmission)
        #expect(sent.destination == SampleNetwork.peerHardware)
        #expect(sent.linkProtocol == .ipv4)
        #expect(sent.packet.count == 28 + byteCount)
        #expect(Self.udp(sent) == Self.udp(to: SampleNetwork.peer, data))
        #expect(bench.drain().isEmpty)
    }

    @Test func aChecksumThatComesOutAsZeroIsSentAsAllOnes() throws {
        let bench = try InterfaceBench()
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)

        // With the checksum of the datagram that has zeros there, the data makes the whole sum zero.
        let sum = Self.udp(to: SampleNetwork.peer, [0, 0])[6..<8]

        guard case .transmit(let transmission) = bench.send(Array(sum), to: SampleNetwork.peer) else {
            Issue.record("the neighbor is known")
            return
        }

        #expect(Array(Self.udp(bench.sent(transmission))[6..<8]) == [0xff, 0xff])
    }

    @Test func aDatagramWaitsForTheNeighborsAnswer() throws {
        let bench = try InterfaceBench()

        #expect(bench.send([1, 2], to: SampleNetwork.peer) == .held)
        #expect(bench.drain() == [Self.request(for: SampleNetwork.peer)])
        #expect(bench.nanosecondsToDeadline == Self.second)
        #expect(bench.answer(SampleNetwork.peer, SampleNetwork.peerHardware) == .consumed)

        let packets = bench.drain()
        #expect(packets.map(\.destination) == [SampleNetwork.peerHardware])
        #expect(Self.udp(packets.first) == Self.udp(to: SampleNetwork.peer, [1, 2]))
        #expect(bench.nanosecondsToDeadline == nil, "nothing is left to wait for")
    }

    @Test func distantHostsShareTheGatewaysAddress() throws {
        let bench = try InterfaceBench()

        #expect(bench.send([1], to: SampleNetwork.distant) == .held)
        #expect(bench.drain() == [Self.request(for: SampleNetwork.gateway)])
        #expect(bench.answer(SampleNetwork.gateway, SampleNetwork.gatewayHardware) == .consumed)

        let packets = bench.drain()
        #expect(packets.map(\.destination) == [SampleNetwork.gatewayHardware])
        #expect(Self.udp(packets.first) == Self.udp(to: SampleNetwork.distant, [1]))
    }

    @Test func onlyTheLatestDatagramWaitsForANeighbor() throws {
        let bench = try InterfaceBench()

        #expect(bench.send(SamplePackets.data(100), to: SampleNetwork.peer) == .held)
        #expect(bench.send([2], to: SampleNetwork.peer) == .held)
        #expect(bench.replacedDatagramCount == 1)
        #expect(bench.drain() == [Self.request(for: SampleNetwork.peer)], "one request for both")
        #expect(bench.answer(SampleNetwork.peer, SampleNetwork.peerHardware) == .consumed)

        let packets = bench.drain()
        #expect(packets.map { $0.packet.count } == [29])
        #expect(Self.udp(packets.first) == Self.udp(to: SampleNetwork.peer, [2]))
    }

    @Test func aSilentNeighborIsAskedOnceASecondThreeTimes() throws {
        let bench = try InterfaceBench()
        let request = Self.request(for: SampleNetwork.peer)

        #expect(bench.send([1], to: SampleNetwork.peer) == .held)

        for _ in 0..<3 {
            #expect(bench.drain() == [request])
            bench.wait(nanoseconds: Self.second - 1)
            #expect(bench.drain().isEmpty, "a request before its time")
            bench.wait(nanoseconds: 1)
        }

        #expect(bench.drain().isEmpty)
        #expect(bench.unansweredDatagramCount == 1)
        #expect(bench.nanosecondsToDeadline == nil)
        #expect(bench.answer(SampleNetwork.peer, SampleNetwork.peerHardware) == .dropped(.unsolicitedReply))
        #expect(bench.drain().isEmpty, "the datagram is gone")

        // The next datagram starts over.
        #expect(bench.send([2], to: SampleNetwork.peer) == .held)
        #expect(bench.drain() == [request])
    }

    @Test func anAddressIsAskedForAgainWhenItsTimeIsOver() throws {
        let bench = try InterfaceBench()
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)

        bench.wait(nanoseconds: Self.minute - 1)
        guard case .transmit = bench.send([1], to: SampleNetwork.peer) else {
            Issue.record("the address is still good")
            return
        }

        bench.wait(nanoseconds: 1)
        #expect(bench.send([2], to: SampleNetwork.peer) == .held)
        #expect(bench.drain() == [Self.request(for: SampleNetwork.peer)])

        let moved: [UInt8] = [2, 0, 0, 0, 0, 0x77]
        #expect(bench.answer(SampleNetwork.peer, moved) == .consumed)
        #expect(bench.drain().map(\.destination) == [moved])
    }

    @Test func anAnswerForgottenBeforeItWasUsedIsAskedForAgain() throws {
        let bench = try InterfaceBench()

        #expect(bench.send([1], to: SampleNetwork.peer) == .held)
        #expect(bench.drain().count == 1)
        #expect(bench.answer(SampleNetwork.peer, SampleNetwork.peerHardware) == .consumed)
        bench.wait(nanoseconds: Self.minute)

        #expect(bench.drain() == [Self.request(for: SampleNetwork.peer)])
        #expect(bench.answer(SampleNetwork.peer, SampleNetwork.peerHardware) == .consumed)
        #expect(bench.drain().map(\.linkProtocol) == [.ipv4])
    }

    @Test func neighborsThatDoNotAnswerTakeNoMoreThanTheirPlaces() throws {
        let bench = try InterfaceBench(limits: InterfaceLimits(neighborCount: 3, heldDatagramCount: 2))

        #expect(bench.send([1], to: [10, 0, 2, 101]) == .held)
        #expect(bench.send([2], to: [10, 0, 2, 102]) == .held)
        #expect(bench.send([3], to: [10, 0, 2, 103]) == .refused(.noRoom))
        #expect(bench.send([4], to: [10, 0, 2, 102]) == .held, "in place of the one before")
        #expect(
            bench.drain() == [Self.request(for: [10, 0, 2, 101]), Self.request(for: [10, 0, 2, 102])],
            "a refused datagram asks for nobody")

        // A known neighbor needs no place to wait.
        bench.introduce(SampleNetwork.peer, SampleNetwork.peerHardware)
        guard case .transmit = bench.send([5], to: SampleNetwork.peer) else {
            Issue.record("the neighbor is known")
            return
        }
    }

    @Test func aFullTableForgetsTheNeighborHeardLongestAgo() throws {
        let bench = try InterfaceBench(limits: InterfaceLimits(neighborCount: 3, heldDatagramCount: 2))
        let hosts: [[UInt8]] = (1...4).map { [10, 0, 2, 100 + $0] }

        for host in hosts.prefix(3) {
            bench.introduce(host, [2, 0, 0, 0, 1, host[3]])
            bench.wait(nanoseconds: 1)
        }

        // The first is heard again, so the second is now the oldest.
        bench.introduce(hosts[0], [2, 0, 0, 0, 1, hosts[0][3]])
        bench.introduce(hosts[3], [2, 0, 0, 0, 1, hosts[3][3]])

        for (index, host) in hosts.enumerated() where index != 1 {
            guard case .transmit = bench.send([1], to: host) else {
                Issue.record("host \(index) is known")
                continue
            }
        }
        #expect(bench.send([1], to: hosts[1]) == .held)
    }

    @Test func whatCannotBeSentIsRefusedAndChangesNothing() throws {
        let bench = try InterfaceBench(hasGateway: false)
        let nowhere: [[UInt8]] = [
            SampleNetwork.distant, SampleNetwork.host, SampleNetwork.subnetBroadcast, [10, 0, 2, 0],
            SampleNetwork.limitedBroadcast, [224, 0, 0, 1], [127, 0, 0, 1], [0, 0, 0, 0],
        ]

        for destination in nowhere {
            #expect(bench.send([1], to: destination) == .refused(.noRoute), "\(destination)")
        }

        #expect(bench.send(SamplePackets.data(1473), to: SampleNetwork.peer) == .refused(.tooLong))
        #expect(bench.drain().isEmpty)
        #expect(bench.nanosecondsToDeadline == nil)
    }
}
