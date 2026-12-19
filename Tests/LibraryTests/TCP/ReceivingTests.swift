import TCP
import Testing

struct ReceivingTests {
    private static let full = ConnectionBench.segmentByteCount

    /// Gives `bench` full segments of one stream, from byte `start` on.
    private static func fill(_ bench: ConnectionBench, segments count: Int, from start: Int = 0) {
        for index in 0..<count {
            let offset = start + index * full
            #expect(bench.receive(at: offset, SampleSegment.data(full, from: offset)) == .accepted)
        }
    }

    @Test func dataIsReadInAnyPieces() throws {
        let bench = try ConnectionBench.established()
        bench.receive([1, 2, 3])
        bench.receive(at: 3, [4, 5])

        #expect(bench.read(2) == [1, 2])
        #expect(bench.read(9) == [3, 4, 5])
        #expect(bench.readOutcome() == .empty)
    }

    @Test func theAcknowledgmentOfOneSegmentWaitsForCompany() throws {
        let bench = try ConnectionBench.established()
        bench.receive([1, 2, 3])

        #expect(bench.drain().isEmpty)
        #expect(bench.nanosecondsToDeadline == ConnectionBench.acknowledgmentDelay)

        bench.wait(nanoseconds: ConnectionBench.acknowledgmentDelay - 1)
        #expect(bench.drain().isEmpty)

        bench.wait(nanoseconds: 1)
        #expect(bench.drain() == [.init(acknowledgment: 3, window: ConnectionBench.window - 3)])
        #expect(bench.nanosecondsToDeadline == nil)
    }

    @Test func everySecondSegmentIsAcknowledgedAtOnce() throws {
        let bench = try ConnectionBench.established()
        Self.fill(bench, segments: 2)

        #expect(bench.drain() == [.init(acknowledgment: 2 * Self.full, window: 2 * Self.full)])
    }

    @Test func anAcknowledgmentTravelsWithData() throws {
        let bench = try ConnectionBench.established()
        bench.receive([1, 2, 3])
        #expect(bench.write([9]) == .accepted(1))

        #expect(
            bench.drain() == [
                .init(
                    bits: [.acknowledge, .push], acknowledgment: 3, window: ConnectionBench.window - 3, payload: [9])
            ])
        #expect(bench.nanosecondsToDeadline == nil)
    }

    @Test func repeatedDataIsAcknowledgedAndNotReadTwice() throws {
        let bench = try ConnectionBench.established()
        bench.receive([1, 2, 3])
        #expect(bench.receive([1, 2, 3]) == .dropped)

        #expect(bench.drain() == [.init(acknowledgment: 3, window: ConnectionBench.window - 3)])
        #expect(bench.receive([1, 2, 3, 4, 5]) == .accepted, "the end of it is new")
        #expect(bench.read() == [1, 2, 3, 4, 5])
    }

    @Test func dataPastAGapIsAskedForAgain() throws {
        let bench = try ConnectionBench.established()
        bench.receive(at: 3, [4, 5])

        #expect(bench.readOutcome() == .empty)
        #expect(bench.drain() == [.init()], "the first byte is still expected")

        bench.receive([1, 2, 3])
        bench.receive(at: 3, [4, 5])
        #expect(bench.read() == [1, 2, 3, 4, 5])
    }

    @Test func theWindowNeverShrinksAndOpensByWholeSegments() throws {
        let bench = try ConnectionBench.established()

        // The room behind the window is larger than it, but by too little to say so.
        Self.fill(bench, segments: 2)
        #expect(bench.drain() == [.init(acknowledgment: 2920, window: 2920)])

        Self.fill(bench, segments: 2, from: 2920)
        #expect(bench.drain() == [.init(acknowledgment: 5840, window: 0)])

        // With the 304 bytes that were never offered, 1155 read are one short of a segment.
        #expect(bench.read(1155) == SampleSegment.data(1155))
        #expect(bench.drain().isEmpty)

        #expect(bench.read(1) == SampleSegment.data(1, from: 1155))
        #expect(bench.drain() == [.init(acknowledgment: 5840, window: Self.full)])

        Self.fill(bench, segments: 1, from: 5840)
        #expect(bench.read() == SampleSegment.data(6144, from: 1156), "the queue has gone round")
    }

    @Test func aClosedWindowTakesAcknowledgmentsButNoData() throws {
        let bench = try ConnectionBench.established()
        #expect(bench.write([7, 8]) == .accepted(2))
        Self.fill(bench, segments: 4)
        _ = bench.drain()

        #expect(bench.receive(at: 5840, acknowledging: 2, [1]) == .accepted)
        #expect(bench.connection.writableByteCount == ConnectionBench.capacity, "the two bytes arrived")
        #expect(bench.drain() == [.init(sequence: 2, acknowledgment: 5840, window: 0)])
        #expect(bench.read()?.count == 5840)
    }

    @Test func dataPastTheWindowIsCutOff() throws {
        let bench = try ConnectionBench.established()
        Self.fill(bench, segments: 3)
        _ = bench.drain()

        bench.receive([.acknowledge, .finish], at: 4380, SampleSegment.data(1470, from: 4380))

        #expect(bench.connection.state == .established, "the FIN lies past the window as well")
        #expect(bench.drain() == [.init(acknowledgment: 5840, window: 0)])
        #expect(bench.read() == SampleSegment.data(5840))
    }
}
