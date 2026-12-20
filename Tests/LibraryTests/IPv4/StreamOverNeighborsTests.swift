import IPv4
import TCP
import Testing

/// A TCP stream whose neighbor has to be asked for, with both libraries used as a service uses them.
struct StreamOverNeighborsTests {
    /// The host: its interface, its connections and the order in which they send.
    private final class Host {
        let bench: InterfaceBench
        private(set) var table: ConnectionTable
        private var segment: [UInt8]

        /// The moment for both libraries.
        private var moment: TransportInstant { TransportInstant(nanoseconds: bench.now.nanoseconds) }

        init() throws {
            let connection = try #require(ConnectionLimits())
            let limits = try #require(TableLimits(connection: connection))
            let secret = HashKey([UInt8](repeating: 3, count: HashKey.byteCount).span)

            bench = try InterfaceBench()
            table = ConnectionTable(
                localAddress: SampleNetwork.address(SampleNetwork.host).rawValue, secret: try #require(secret),
                limits: limits)
            table.listen(on: 7, connectionLimit: limits.connectionCount)
            segment = [UInt8](repeating: 0, count: connection.outputByteCount)
        }

        /// Takes a segment of the peer from its packet. A SYN says that the peer takes 1460 bytes.
        func receive(_ flags: UInt8, sequence: UInt32, acknowledgment: UInt32) throws {
            var bytes = SamplePackets.bigEndian(50_000) + SamplePackets.bigEndian(7)
            bytes += [sequence, acknowledgment].flatMap { number in
                SamplePackets.bigEndian(Int(number >> 16)) + SamplePackets.bigEndian(Int(number & 0xffff))
            }
            let options = flags == StreamOverNeighborsTests.synchronize ? [2, 4] + SamplePackets.bigEndian(1460) : []
            bytes += [UInt8(20 + options.count) << 2, flags] + SamplePackets.bigEndian(65_535) + [0, 0, 0, 0]
            bytes += options

            let pseudoHeader =
                SampleNetwork.peer + SampleNetwork.host + [0, SamplePackets.tcp] + SamplePackets.bigEndian(bytes.count)
            bytes.replaceSubrange(16..<18, with: SamplePackets.checksum(pseudoHeader + bytes))

            let packet = SamplePackets.ipv4(
                SamplePackets.tcp, from: SampleNetwork.peer, to: SampleNetwork.host, bytes)

            guard case .segment(let received) = bench.receive(packet) else {
                Issue.record("the segment did not arrive")
                return
            }

            let data = packet.span.extracting(received.bytes)
            let header = try SegmentHeader(in: data)
            table.receive(
                data.extracting(header.payload), under: header, from: received.source.rawValue, now: moment)
        }

        /// Everything the host sends now, without its Ethernet headers.
        func drain() -> [InterfaceBench.Sent] {
            var sent = bench.drain()

            if bench.takeRouteChange() {
                table.resumePostponed()
            }

            while let address = table.nextDestination(now: moment) {
                let destination = (0..<4).map { UInt8(truncatingIfNeeded: address >> UInt32(24 - 8 * $0)) }

                guard bench.prepareRoute(to: destination) != .resolving else {
                    table.postponeNext()
                    continue
                }

                var span = segment.mutableSpan
                guard let outgoing = table.nextSegment(into: &span, now: moment) else { break }

                if let packet = bench.sendSegment(Array(segment.prefix(outgoing.byteCount)), to: destination) {
                    sent.append(packet)
                }
            }

            return sent + bench.drain()
        }

        func accept() -> ConnectionID? { table.accept(on: 7) }

        func write(_ bytes: [UInt8], to id: ConnectionID) -> WriteOutcome { table.write(bytes.span, to: id) }
    }

    private static let second: UInt64 = 1_000_000_000
    fileprivate static let synchronize: UInt8 = 2
    private static let acknowledge: UInt8 = 16

    /// The sequence number of a segment in a packet without options.
    private static func sequence(of packet: [UInt8]) -> UInt32 {
        packet[24..<28].reduce(0) { $0 << 8 | UInt32($1) }
    }

    @Test func anExpiredNeighborCostsAStreamNoSegment() throws {
        let host = try Host()

        // The answer to the SYN waits for the neighbor too.
        try host.receive(Self.synchronize, sequence: 99, acknowledgment: 0)
        #expect(host.drain().map(\.linkProtocol) == [.arp])
        _ = host.bench.answer(SampleNetwork.peer, SampleNetwork.peerHardware)
        let answer = try #require(host.drain().first)
        let initial = Self.sequence(of: answer.packet)
        try host.receive(Self.acknowledge, sequence: 100, acknowledgment: initial &+ 1)
        let connection = try #require(host.accept())

        #expect(host.write(SamplePackets.data(1460), to: connection) == .accepted(1460))
        #expect(host.drain().map { Self.sequence(of: $0.packet) } == [initial &+ 1])
        try host.receive(Self.acknowledge, sequence: 100, acknowledgment: initial &+ 1461)

        // The stream goes on once the address is too old to use. The first request is lost.
        host.bench.wait(nanoseconds: 61 * Self.second)
        #expect(host.write(SamplePackets.data(2920), to: connection) == .accepted(2920))
        #expect(host.drain().map(\.linkProtocol) == [.arp])
        #expect(host.table.nextDeadline == nil, "no time runs for what was not sent")
        host.bench.wait(nanoseconds: Self.second)
        #expect(host.drain().map(\.linkProtocol) == [.arp])

        _ = host.bench.answer(SampleNetwork.peer, SampleNetwork.peerHardware)
        let sent = host.drain()
        #expect(sent.allSatisfy { $0.linkProtocol == .ipv4 })
        #expect(sent.map { Self.sequence(of: $0.packet) } == [initial &+ 1461, initial &+ 2921])
        #expect(sent.map(\.packet.count) == [1500, 1500])
    }
}
