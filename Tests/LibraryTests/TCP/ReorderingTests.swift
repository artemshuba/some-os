import TCP
import Testing

/// Data that comes out of order.
struct ReorderingTests {
    @Test func dataPastAGapWaitsForWhatIsMissing() throws {
        let bench = try ConnectionBench.established()
        bench.receive(at: 3, [4, 5])

        #expect(bench.readOutcome() == .empty)
        #expect(bench.drain() == [.init()], "the first byte is still expected")

        bench.receive([1, 2, 3])
        #expect(
            bench.drain() == [.init(acknowledgment: 5, window: ConnectionBench.window - 5)],
            "a peer that repairs a loss hears at once")
        #expect(bench.read() == [1, 2, 3, 4, 5])
    }

    /// The peer counts acknowledgments to tell a loss, so those of one batch are not made one.
    @Test func eachSegmentPastAGapIsAnswered() throws {
        let bench = try ConnectionBench.established()

        for index in 1...3 {
            bench.receive(at: index * 10, SampleSegment.data(10, from: index * 10))
        }

        #expect(bench.drain() == [.init(), .init(), .init()])

        for index in 4...20 {
            bench.receive(at: index * 10, SampleSegment.data(10, from: index * 10))
        }

        #expect(bench.drain().count == 4, "more would say nothing new")
    }

    @Test func aGapThatIsFilledInTheSameBatchIsNoLoss() throws {
        let bench = try ConnectionBench.established()
        bench.receive(at: 1, [2])
        bench.receive(at: 2, [3])
        bench.receive([1])

        #expect(bench.drain() == [.init(acknowledgment: 3, window: ConnectionBench.window - 3)])
        #expect(bench.read() == [1, 2, 3])
    }

    @Test func onlyAFewRangesAreKept() throws {
        let bench = try ConnectionBench.established()

        for offset in [2, 4, 6, 8, 10] {
            bench.receive(at: offset, SampleSegment.data(1, from: offset))
        }

        for offset in [1, 3, 5, 7, 9] {
            bench.receive(at: offset, SampleSegment.data(1, from: offset))
        }

        // The last range found no room, but the next expected byte always does.
        bench.receive(SampleSegment.data(1))
        #expect(bench.read() == SampleSegment.data(10))
    }

    @Test func piecesInAnyOrderAndOverlapMakeTheStream() throws {
        var random = RandomBytes(seed: 0x0dd)
        let stream = SampleSegment.data(ConnectionBench.window)

        for _ in 0..<200 {
            let bench = try ConnectionBench.established()
            var read: [UInt8] = []

            for _ in 0..<20_000 where read.count < stream.count {
                let start = max(random.next(below: stream.count + 500) - 500, 0)
                let end = min(start + 1 + random.next(below: 1460), stream.count)
                bench.receive(at: start, Array(stream[start..<end]))
                #expect(bench.drain().allSatisfy { $0.acknowledgment >= read.count })
                read += bench.read(1 + random.next(below: 3000)) ?? []
            }

            #expect(read == stream)
        }
    }

    @Test func nothingCountsPastTheEnd() throws {
        let bench = try ConnectionBench.established()
        bench.receive([.finish, .acknowledge], at: 2, [3])
        bench.receive(at: 2, [3, 4, 5])
        bench.receive([.finish, .acknowledge], at: 8, [9])
        bench.receive([1, 2])

        #expect(bench.connection.state == .closeWait)
        #expect(bench.read() == [1, 2, 3])
        #expect(bench.readOutcome() == .finished)
    }

    @Test func anEndBeforeWhatHasComeIsNoEnd() throws {
        let bench = try ConnectionBench.established()
        bench.receive(at: 4, [5, 6])
        bench.receive([.finish, .acknowledge], at: 1, [2])
        bench.receive([1, 2, 3, 4])

        #expect(bench.connection.state == .established)
        #expect(bench.read() == [1, 2, 3, 4, 5, 6])
    }
}
