import Testing

@testable import TCP

/// How much a connection has under way, and how it takes duplicate acknowledgments.
struct CongestionTests {
    private static let full = ConnectionBench.segmentByteCount

    /// The peer's window in every test: more than the network takes at first.
    private static let window = 60_000

    /// A connection with room to write much, its peer's answers coming at once.
    private static func established() throws -> ConnectionBench {
        let limits = ConnectionLimits(sendCapacity: 100 * full)
        let bench = try ConnectionBench(peerWindow: window, limits: limits)
        _ = bench.drain()
        bench.receive(window: window)
        #expect(bench.write(SampleSegment.data(100 * full)) == .accepted(100 * full))
        return bench
    }

    /// The numbers of the segments, counted in full ones.
    private static func places(_ segments: [ConnectionBench.Sent]) -> [Int] {
        segments.map { $0.sequence / full }
    }

    private static func acknowledge(_ count: Int, _ bench: ConnectionBench) -> [Int] {
        bench.receive(acknowledging: count * full, window: window)
        return places(bench.drain())
    }

    @Test func aConnectionBeginsWithThreeSegmentsAndGrowsWithEachAnswer() throws {
        let bench = try Self.established()

        #expect(Self.places(bench.drain()) == [0, 1, 2])
        #expect(Self.acknowledge(1, bench) == [3, 4])
        #expect(Self.acknowledge(2, bench) == [5, 6])
        #expect(Self.acknowledge(5, bench) == [7, 8, 9, 10], "an answer to three counts for one")
    }

    /// The case of RFC 5681, 3.2, with one segment lost.
    @Test func threeDuplicatesSendTheLostSegmentAgain() throws {
        let bench = try Self.established()
        _ = bench.drain()
        _ = Self.acknowledge(3, bench)
        // The window is 4 segments, 3 to 6, and the first of them is lost.
        #expect(Self.acknowledge(3, bench) == [7], "the first duplicate lets one more go")
        #expect(Self.acknowledge(3, bench) == [8])
        #expect(Self.acknowledge(3, bench) == [3], "the third says that the segment is lost")
        #expect(bench.nanosecondsToDeadline == ConnectionBench.second)

        // Half of the four that were under way, and one for each that arrived.
        #expect(Self.acknowledge(3, bench).isEmpty)
        #expect(Self.acknowledge(3, bench) == [9])

        // The answer to all of it ends the recovery with a window of two.
        #expect(Self.acknowledge(10, bench) == [10, 11])
        #expect(Self.acknowledge(11, bench) == [12])
        #expect(Self.acknowledge(12, bench) == [13, 14], "above the threshold it grows by one a round trip")
    }

    /// RFC 6582, 3.2, step 3: an answer to a part shows the next loss.
    @Test func anAnswerToAPartSendsTheNextLostSegment() throws {
        let bench = try Self.established()
        _ = bench.drain()
        _ = Self.acknowledge(3, bench)

        for _ in 0..<2 {
            _ = Self.acknowledge(3, bench)
        }

        #expect(Self.acknowledge(3, bench) == [3])
        bench.wait(nanoseconds: 100_000_000)
        #expect(Self.acknowledge(5, bench).first == 5)
        #expect(bench.nanosecondsToDeadline == ConnectionBench.second)

        bench.wait(nanoseconds: 100_000_000)
        #expect(Self.acknowledge(7, bench).first == 7)
        #expect(bench.nanosecondsToDeadline == ConnectionBench.second * 9 / 10, "only the first starts the timer anew")
    }

    @Test func whatIsNoDuplicateIsNotCounted() throws {
        let bench = try Self.established()
        _ = bench.drain()

        for offset in 0..<3 {
            bench.receive(at: offset, window: Self.window, [1])
        }

        for change in 1...3 {
            bench.receive(at: 3, window: Self.window + change)
        }

        #expect(bench.drain().allSatisfy { $0.payload.isEmpty })
    }

    /// RFC 6582, section 4: the peer answers segments that were sent again for nothing.
    @Test func duplicatesAfterATimeoutAreNoNewLoss() throws {
        let bench = try Self.established()
        _ = bench.drain()
        _ = Self.acknowledge(3, bench)
        #expect(bench.drainAtDeadline().map { Self.places($0.segments) } == [3])

        #expect(Self.acknowledge(5, bench) == [5, 6])

        for _ in 0..<5 {
            #expect(!Self.acknowledge(5, bench).contains(5))
        }
    }

    /// Advance the acknowledgment in window-sized steps without allocating a long stream.
    @Test func aLongStreamStillRecoversAfterThreeDuplicates() {
        let initial = SequenceNumber(rawValue: .max - 10)
        var congestion = CongestionWindow(segmentByteCount: Self.full, initial: initial)
        var acknowledged = initial

        for _ in 0..<40_000 {
            acknowledged = acknowledged.advanced(by: Self.window)
            _ = congestion.acknowledge(acknowledged, count: Self.window, flight: 0)
        }

        let flight = 4 * Self.full
        let end = acknowledged.advanced(by: flight)

        for duplicate in 1...3 {
            let retry = congestion.noteDuplicate(of: acknowledged, flight: flight, end: end)
            #expect(retry == (duplicate == 3))
        }
    }

    @Test func aPauseHasTheConnectionBeginAnew() throws {
        let limits = ConnectionLimits(sendCapacity: 100 * Self.full)
        let bench = try ConnectionBench(peerWindow: Self.window, limits: limits)
        _ = bench.drain()
        bench.receive(window: Self.window)
        _ = bench.write(SampleSegment.data(20 * Self.full))
        var sent = bench.drain()
        var count = 0

        while !sent.isEmpty {
            count += sent.count
            bench.receive(acknowledging: count * Self.full, window: Self.window)
            sent = bench.drain()
        }

        #expect(count == 20)
        bench.wait(nanoseconds: ConnectionBench.second)
        _ = bench.write(SampleSegment.data(20 * Self.full))
        #expect(bench.drain().count == 3)
    }
}
