import TCP
import Testing

/// What segments that do not fit the connection do to it: at most they have the peer told where the
/// connection stands. The cases follow those of gVisor's `tcp_outside_the_window_test` and
/// `tcp_unacc_seq_ack_test` (Apache License 2.0), with the outcomes RFC 9293 asks for.
struct UnacceptableSegmentTests {
    /// The longest the answer to a segment without data is held back.
    private static let challengeInterval: UInt64 = 500_000_000

    @Test(
        arguments: [.synchronize, [.synchronize, .acknowledge], .acknowledge] as [SampleSegment.Bits], [1, 2, 9000])
    func aSegmentPastTheWindowIsAnsweredNotTooOften(bits: SampleSegment.Bits, offset: Int) throws {
        let bench = try ConnectionBench.established()
        let sequence = ConnectionBench.window + offset

        #expect(bench.receive(bits, at: sequence) == .dropped)
        #expect(bench.drain() == [.init()])

        #expect(bench.receive(bits, at: sequence) == .dropped)
        #expect(bench.drain().isEmpty, "two sides that disagree would answer for ever")

        bench.wait(nanoseconds: Self.challengeInterval)
        bench.receive(bits, at: sequence)
        #expect(bench.drain() == [.init()])
    }

    @Test func aPeerThatFilledTheWindowStillAcknowledges() throws {
        let bench = try ConnectionBench.established()
        _ = bench.write([7, 8])
        _ = bench.drain()

        // The first segment was lost, and the rest of the window is under way.
        bench.receive(at: 1460, SampleSegment.data(4380))
        #expect(bench.drain() == [.init(sequence: 2)])

        #expect(bench.receive(at: ConnectionBench.window, acknowledging: 2) == .accepted)
        #expect(bench.connection.writableByteCount == ConnectionBench.capacity)
        #expect(bench.drain().isEmpty)
    }

    @Test(arguments: [0, 1, 2])
    func dataPastTheWindowIsAlwaysAnswered(offset: Int) throws {
        let bench = try ConnectionBench.established()

        for _ in 0..<3 {
            #expect(bench.receive(at: ConnectionBench.window + offset, [1, 2, 3]) == .dropped)
            #expect(bench.drain() == [.init()])
        }

        #expect(bench.readOutcome() == .empty)
    }

    @Test func aProbeBeforeTheWindowIsAnswered() throws {
        let bench = try ConnectionBench.established()

        #expect(bench.receive(at: -1) == .dropped)
        #expect(bench.drain() == [.init()])
    }

    @Test(arguments: [1, 2, 8001])
    func anAcknowledgmentOfWhatWasNotSentIsAnswered(acknowledgment: Int) throws {
        let bench = try ConnectionBench.established()

        #expect(bench.receive(acknowledging: acknowledgment, [1, 2, 3]) == .dropped)
        #expect(bench.drain() == [.init()])
        #expect(bench.readOutcome() == .empty)
    }

    @Test func dataWithAnOldAcknowledgmentCountsIfItIsNotTooOld() throws {
        let bench = try ConnectionBench.established()

        #expect(bench.receive(acknowledging: -8001, [1]) == .dropped, "older than the largest window")
        #expect(bench.receive(acknowledging: -8000, [1]) == .accepted)
        #expect(bench.read() == [1])
    }

    @Test func dataWithoutAnAcknowledgmentIsDropped() throws {
        let bench = try ConnectionBench.established()

        #expect(bench.receive([], [1, 2, 3]) == .dropped)
        #expect(bench.drain().isEmpty)
        #expect(bench.readOutcome() == .empty)
    }

    @Test func onlyAResetAtTheExpectedNumberIsObeyed() throws {
        let bench = try ConnectionBench.established()

        #expect(bench.receive(.reset, at: -1) == .dropped)
        #expect(bench.receive(.reset, at: ConnectionBench.window) == .dropped)
        #expect(bench.drain().isEmpty, "a reset outside the window is not answered")

        #expect(bench.receive(.reset, at: 1) == .dropped)
        #expect(bench.drain() == [.init()], "the peer is asked whether it meant that")
        #expect(bench.connection.state == .established)

        #expect(bench.receive(.reset, at: 0) == .accepted)
        #expect(bench.connection.state == .closed)
    }

    @Test func aSynchronizeInsideTheWindowIsAskedAbout() throws {
        let bench = try ConnectionBench.established()

        #expect(bench.receive(.synchronize, at: 10) == .dropped)
        #expect(bench.drain() == [.init()])
        #expect(bench.connection.state == .established)
    }
}
