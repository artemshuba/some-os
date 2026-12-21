import TCP
import Testing

/// How segments wait until the way to their host is known.
struct PostponementTests {
    private static let second: UInt64 = 1_000_000_000

    @Test func theNextDestinationStaysUntilItsSegmentIsTaken() throws {
        let bench = try TableBench()
        let client = TableClient(bench, address: 9)
        #expect(bench.nextDestination() == nil)

        try client.send(.synchronize, at: -1)
        #expect(bench.nextDestination() == 9)
        #expect(bench.nextDestination() == 9)
        #expect(client.received().map(\.bits) == [[.synchronize, .acknowledge]])
        #expect(bench.nextDestination() == nil)
    }

    @Test func whoWaitsDoesNotHoldUpTheOthers() throws {
        let bench = try TableBench()
        let first = TableClient(bench, address: 1)
        let second = TableClient(bench, address: 2)
        try first.send(.synchronize, at: -1)
        try second.send(.synchronize, at: -1)

        #expect(bench.nextDestination() == 1)
        bench.use { $0.postponeNext() }
        #expect(bench.drain().map(\.remoteAddress) == [2])

        bench.use { $0.resumePostponed() }
        #expect(bench.drain().map(\.remoteAddress) == [1])
    }

    @Test func noTimeRunsForASegmentThatWasNotMade() throws {
        let bench = try TableBench()
        try TableClient(bench).send(.synchronize, at: -1)

        #expect(bench.nextDestination() == 1)
        bench.use { $0.postponeNext() }
        #expect(bench.use { $0.nextDeadline } == nil)
        bench.wait(nanoseconds: 300 * Self.second)
        #expect(bench.drain().isEmpty)

        bench.use { $0.resumePostponed() }
        #expect(bench.drain().count == 1)
        bench.wait(nanoseconds: Self.second - 1)
        #expect(bench.drain().isEmpty, "the wait for an answer begins when the segment goes")
        bench.wait(nanoseconds: 1)
        #expect(bench.drain().count == 1)
    }

    @Test func aStreamGoesOnWhereItStoppedWhenItsHostWasLost() throws {
        let bench = try TableBench()
        var client = TableClient(bench)
        let id = try client.connect()
        _ = bench.drain()
        #expect(bench.write([UInt8](repeating: 5, count: 3000), to: id) == .accepted(3000))

        #expect(bench.nextDestination() == 1)
        bench.use { $0.postponeNext() }
        #expect(bench.drain().isEmpty)

        // What comes meanwhile is taken, and its answer waits as well.
        try client.send(at: 0, [1, 2, 3])
        #expect(bench.nextDestination() == 1)
        bench.use { $0.postponeNext() }
        #expect(bench.drain().isEmpty)

        bench.use { $0.resumePostponed() }
        let segments = client.received()
        #expect(segments.map(\.payload.count) == [1460, 1460])
        #expect(segments.first?.sequence == client.hostInitial &+ 1, "no byte was skipped")
    }

    @Test func answersWithoutAConnectionWaitInTheirOwnRoom() throws {
        let bench = try TableBench()

        for address in 1...20 {
            try TableClient(bench, address: UInt32(address)).send(at: 0)

            if bench.nextDestination() != nil {
                bench.use { $0.postponeNext() }
            }
        }

        #expect(bench.drain().isEmpty)
        bench.use { $0.resumePostponed() }
        let sent = bench.drain()
        #expect(sent.map(\.remoteAddress) == Array(1...8), "no more wait than there is room for")
        #expect(sent.allSatisfy { $0.segment.bits == .reset })
    }

    @Test func theWayToASilentPeerIsDoubtedFromTheThirdWaitOn() throws {
        let bench = try TableBench()
        var client = TableClient(bench)
        let id = try client.connect()
        _ = bench.drain()
        #expect(bench.write([1], to: id) == .accepted(1))
        #expect(bench.drainDoubts() == [false])

        for (wait, doubts) in [(1, false), (2, false), (4, true), (8, true)] {
            bench.wait(nanoseconds: UInt64(wait) * Self.second)
            #expect(bench.drainDoubts() == [doubts], "after \(wait) s")
        }

        // Once the peer answers, its way is good again.
        try client.send(acknowledging: 1)
        #expect(bench.write([2], to: id) == .accepted(1))
        #expect(bench.drainDoubts() == [false])
    }

    @Test func aReadTakesNoMoreThanItsLimit() throws {
        let bench = try TableBench()
        var client = TableClient(bench)
        let id = try client.connect()
        try client.send(at: 0, [1, 2, 3, 4, 5])

        var output = [UInt8](repeating: 0, count: 10)
        var span = output.mutableSpan
        #expect(bench.use { $0.read(from: id, atMost: 2, into: &span) } == .bytes(2))
        #expect(Array(output.prefix(3)) == [1, 2, 0])
        #expect(bench.read(id) == [3, 4, 5])
    }
}
