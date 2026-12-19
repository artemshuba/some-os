import TCP
import Testing

/// Whole streams through a connection, and what segments that are wrong in every way do to one.
struct StreamTests {
    /// A peer that keeps to the window it is offered, and checks that the connection keeps to its own.
    private struct Peer {
        static let window = 4000

        var sentByteCount = 0
        var acknowledgedByteCount = 0
        var windowEnd = ConnectionBench.window
        var received: [UInt8] = []
        var hasFinished = false
        var hasSeenFinish = false

        /// Takes what the connection sent. Returns whether it has to be acknowledged.
        mutating func take(_ sent: ConnectionBench.Sent) -> Bool {
            #expect(sent.sequence == received.count + (hasSeenFinish ? 1 : 0), "nothing is sent twice or left out")
            #expect(sent.payload.count <= Self.window)
            #expect(sent.acknowledgment + sent.window >= windowEnd, "a window never shrinks")

            acknowledgedByteCount = sent.acknowledgment
            windowEnd = sent.acknowledgment + sent.window
            received += sent.payload
            hasSeenFinish = hasSeenFinish || sent.bits.contains(.finish)

            return !sent.payload.isEmpty || sent.bits.contains(.finish)
        }
    }

    @Test(arguments: [1, 700, 1460, 6144])
    func aStreamLongerThanTheWindowComesBackWhole(readByteCount: Int) throws {
        let bench = try ConnectionBench.established(peerWindow: Peer.window)
        let stream = SampleSegment.data(readByteCount == 1 ? 20_000 : 200_000)
        var peer = Peer()
        var unwritten: [UInt8] = []

        for _ in 0..<100_000 where !bench.connection.isOver && bench.connection.state != .timeWait {
            // The peer sends what the window takes, and its end after that.
            while peer.sentByteCount < min(stream.count, peer.windowEnd) {
                let end = min(peer.sentByteCount + 1460, stream.count, peer.windowEnd)
                bench.receive(
                    at: peer.sentByteCount, acknowledging: peer.received.count, window: Peer.window,
                    Array(stream[peer.sentByteCount..<end]))
                peer.sentByteCount = end
            }

            if peer.sentByteCount == stream.count, !peer.hasFinished, peer.windowEnd > stream.count {
                bench.receive(
                    [.finish, .acknowledge], at: stream.count, acknowledging: peer.received.count, window: Peer.window)
                peer.hasFinished = true
            }

            // The host echoes what it reads, and closes once there is no more.
            if unwritten.isEmpty {
                if let bytes = bench.read(readByteCount) {
                    unwritten = bytes
                } else if bench.readOutcome() == .finished {
                    bench.close()
                }
            }

            if case .accepted(let count) = bench.write(unwritten) {
                unwritten.removeFirst(count)
            }

            for sent in bench.drain() where peer.take(sent) {
                bench.receive(
                    at: peer.sentByteCount + (peer.hasFinished ? 1 : 0),
                    acknowledging: peer.received.count + (peer.hasSeenFinish ? 1 : 0), window: Peer.window)
            }

            bench.wait(nanoseconds: 50_000_000)
        }

        #expect(peer.received == stream)
        #expect(bench.connection.isOver)
        #expect(bench.connection.ending == .finished)
    }

    @Test func randomSegmentsNeitherStopAConnectionNorFillIt() throws {
        var random = RandomBytes(seed: 0x5eed)
        var bench = try ConnectionBench.established()
        var endCount = 0

        for _ in 0..<50_000 {
            let bits = SampleSegment.Bits(rawValue: UInt8(random.next(below: 64)))
            let isOrdinary = random.next(below: 4) != 0
            let payload = SampleSegment.data(random.next(below: 3) == 0 ? random.next(below: 2000) : 0)

            bench.receive(
                isOrdinary ? .acknowledge : bits, at: random.next(below: 14_000) - 4000,
                acknowledging: random.next(below: 9000) - 2000, window: random.next(below: 65_536), payload)

            switch random.next(below: 40) {
            case 0: bench.close()
            case 1: bench.abort()
            case 2..<10: _ = bench.write(payload)
            case 10..<20: _ = bench.read(1 + random.next(below: 3000))
            default: break
            }

            // Several segments may come before the connection can send.
            guard random.next(below: 3) == 0 else {
                continue
            }

            let sent = bench.drain()
            let holdsData = bench.connection.writableByteCount < ConnectionBench.capacity
            let maySend = [.established, .closeWait].contains(bench.connection.state)
            #expect(!maySend || !holdsData || bench.nanosecondsToDeadline != nil, "a stream never stops for good")
            #expect(sent.count <= 6144 / 28 + 2, "no more than was written, and an acknowledgment")
            #expect(sent.allSatisfy { $0.window <= ConnectionBench.window })
            bench.wait(nanoseconds: UInt64(random.next(below: 300_000_000)))

            if bench.connection.isOver {
                endCount += 1
                bench = try random.next(below: 2) == 0 ? ConnectionBench() : ConnectionBench.established()
            }
        }

        #expect(endCount > 100, "the segments reached every end")
    }

    @Test func aSegmentCutShortAnywhereDoesNoHarm() throws {
        let bench = try ConnectionBench.established()
        let bytes = SampleSegment(
            sequence: ConnectionBench.peerInitial &+ 1, acknowledgment: ConnectionBench.hostInitial &+ 1,
            bits: .acknowledge, window: 8000, options: [1, 1, 1, 1], payload: [1, 2, 3]
        ).bytes

        for count in 0..<24 {
            #expect(bench.receive(bytes: Array(bytes.prefix(count))) == .dropped, "\(count) bytes")
        }

        #expect(bench.receive(bytes: bytes) == .accepted)
        #expect(bench.read() == [1, 2, 3])
    }
}
