import TCP
import Testing

/// What a connection does when the peer does not answer.
struct RetransmissionTests {
    private static let second = ConnectionBench.second

    /// The segment with the bytes of `range` of a stream.
    private static func sent(_ range: Range<Int>, isLast: Bool = false) -> ConnectionBench.Sent {
        .init(
            bits: isLast ? [.acknowledge, .push] : .acknowledge, sequence: range.lowerBound,
            payload: SampleSegment.data(range.count, from: range.lowerBound))
    }

    /// A connection whose peer took `nanoseconds` to answer the SYN.
    private static func established(after nanoseconds: UInt64) throws -> ConnectionBench {
        let bench = try ConnectionBench()
        _ = bench.drain()
        bench.wait(nanoseconds: nanoseconds)
        bench.receive()
        return bench
    }

    // MARK: - Data

    @Test func eachWaitForAnAnswerIsTwiceAsLong() throws {
        let bench = try ConnectionBench.established()
        _ = bench.write(SampleSegment.data(10))
        let segment = bench.drain()
        #expect(segment == [Self.sent(0..<10, isLast: true)])

        for seconds: UInt64 in [1, 2, 4, 8, 16, 32] {
            let retry = try #require(bench.drainAtDeadline())
            #expect(retry.nanoseconds == seconds * Self.second)
            #expect(retry.segments == segment)
        }

        // After 123 seconds, more than the hundred a peer has.
        let last = try #require(bench.drainAtDeadline())
        #expect(last.nanoseconds == 60 * Self.second)
        #expect(last.segments.isEmpty)
        #expect(bench.connection.isOver)
        #expect(bench.connection.ending == .unanswered)
        #expect(bench.readOutcome() == .broken)
    }

    @Test func anAnswerEndsTheWait() throws {
        let bench = try ConnectionBench.established()
        _ = bench.write(SampleSegment.data(10))
        _ = bench.drain()

        bench.wait(nanoseconds: Self.second / 2)
        bench.receive(acknowledging: 4)
        #expect(bench.drain().isEmpty)
        #expect(bench.nanosecondsToDeadline == Self.second, "what is left has its own time")

        bench.receive(acknowledging: 10)
        #expect(bench.nanosecondsToDeadline == nil)
    }

    @Test func theWaitFollowsTheTimeAnswersTake() throws {
        // 800 ms and four times half of that (RFC 6298, 2.2).
        let bench = try Self.established(after: 800_000_000)
        _ = bench.write(SampleSegment.data(10))
        _ = bench.drain()
        #expect(bench.nanosecondsToDeadline == 2_400_000_000)

        // The variation falls to 300 ms, the average stays (RFC 6298, 2.3).
        bench.wait(nanoseconds: 800_000_000)
        bench.receive(acknowledging: 10)
        _ = bench.write(SampleSegment.data(10, from: 10))
        _ = bench.drain()
        #expect(bench.nanosecondsToDeadline == 2_000_000_000)
    }

    /// Karn's algorithm: the answer may be to either of the two (RFC 6298, section 3).
    @Test func theAnswerToARepeatedSegmentIsNotTimed() throws {
        let bench = try ConnectionBench.established()
        _ = bench.write(SampleSegment.data(10))
        _ = bench.drain()
        #expect(bench.drainAtDeadline()?.segments.count == 1)

        bench.receive(acknowledging: 10)
        _ = bench.write(SampleSegment.data(10, from: 10))
        _ = bench.drain()
        #expect(bench.nanosecondsToDeadline == 2 * Self.second, "the longer wait stays until something is timed")

        bench.receive(acknowledging: 20)
        _ = bench.write(SampleSegment.data(10, from: 20))
        _ = bench.drain()
        #expect(bench.nanosecondsToDeadline == Self.second)
    }

    @Test func everythingAfterALossGoesAgainAsAnswersCome() throws {
        let bench = try ConnectionBench.established()
        _ = bench.write(SampleSegment.data(4380))
        #expect(bench.drain().count == 3)

        #expect(bench.drainAtDeadline()?.segments == [Self.sent(0..<1460)], "one segment until the network answers")

        bench.receive(acknowledging: 1460)
        #expect(bench.drain() == [Self.sent(1460..<2920), Self.sent(2920..<4380, isLast: true)])

        // The first three were not lost after all.
        bench.receive(acknowledging: 4380)
        #expect(bench.drain().isEmpty)
        #expect(bench.nanosecondsToDeadline == nil)
    }

    @Test func acknowledgmentsBetweenRetriesNameTheNewestNumber() throws {
        let bench = try ConnectionBench.established()
        _ = bench.write(SampleSegment.data(2920))
        _ = bench.drain()
        _ = bench.drainAtDeadline()

        bench.receive([.acknowledge], at: 1, [2])
        #expect(bench.drain() == [.init(sequence: 2920)], "an older number may lie before the peer's window")
    }

    // MARK: - The first segment and the last

    @Test func theAnswerToASynchronizeGoesFiveTimesMore() throws {
        let bench = try ConnectionBench()
        let answer = bench.drain()

        for seconds: UInt64 in [1, 2, 4, 8, 16] {
            let retry = try #require(bench.drainAtDeadline())
            #expect(retry.nanoseconds == seconds * Self.second)
            #expect(retry.segments == answer)
        }

        #expect(bench.drainAtDeadline()?.segments.isEmpty == true)
        #expect(bench.connection.isOver)
        #expect(bench.connection.ending == .unanswered)
    }

    /// RFC 6298, 5.7, and RFC 5681, 3.1.
    @Test func aConnectionThatLostItsFirstAnswerStartsCarefully() throws {
        let bench = try ConnectionBench()
        _ = bench.drain()
        _ = bench.drainAtDeadline()
        bench.receive()
        _ = bench.write(SampleSegment.data(4380))

        #expect(bench.drain() == [Self.sent(0..<1460)])
        #expect(bench.nanosecondsToDeadline == 3 * Self.second)
    }

    @Test func anEndThatIsLostGoesAgain() throws {
        let bench = try ConnectionBench.established()
        _ = bench.write([1])
        bench.close()
        let last = bench.drain()
        #expect(last.map(\.bits) == [[.finish, .push, .acknowledge]])
        #expect(bench.drainAtDeadline()?.segments == last)

        bench.receive(acknowledging: 1)
        #expect(bench.connection.state == .finishWait1)
        #expect(bench.drainAtDeadline()?.segments == [.init(bits: [.finish, .acknowledge], sequence: 1)])

        bench.receive(acknowledging: 2)
        #expect(bench.connection.state == .finishWait2)
    }

    @Test func aPeerThatNeverClosesIsLeft() throws {
        let bench = try ConnectionBench.established()
        bench.close()
        _ = bench.drain()
        bench.receive(acknowledging: 1)
        #expect(bench.nanosecondsToDeadline == 60 * Self.second)

        bench.wait(nanoseconds: 59 * Self.second)
        bench.receive(acknowledging: 1, [1])
        bench.wait(nanoseconds: Self.second)
        #expect(bench.drain() == [.init(sequence: 1, acknowledgment: 1, window: ConnectionBench.window - 1)])
        #expect(bench.nanosecondsToDeadline == 59 * Self.second, "it still had something to say")

        let last = try #require(bench.drainAtDeadline())
        #expect(last.segments.map(\.bits) == [[.reset, .acknowledge]])
        #expect(bench.connection.ending == .unanswered)
    }

    // MARK: - A closed window

    @Test func aClosedWindowIsProbedAsLongAsThePeerAnswers() throws {
        let bench = try ConnectionBench.established(peerWindow: 1460)
        _ = bench.write(SampleSegment.data(1500))
        _ = bench.drain()
        bench.receive(acknowledging: 1460, window: 0)
        #expect(bench.drain().isEmpty)

        for seconds: UInt64 in [1, 2, 4, 8, 16, 32, 60, 60, 60, 60] {
            let probe = try #require(bench.drainAtDeadline())
            #expect(probe.nanoseconds == seconds * Self.second)
            #expect(probe.segments == [Self.sent(1460..<1461)])
            bench.receive(acknowledging: 1460, window: 0)
            #expect(bench.drain().isEmpty, "the answers are no sign of a loss")
        }

        bench.receive(acknowledging: 1460, window: 1460)
        #expect(bench.drain() == [Self.sent(1460..<1500, isLast: true)], "the refused byte goes with the rest")
        #expect(bench.nanosecondsToDeadline == Self.second, "a probe says nothing about the network")
    }

    /// Between an answer and the next probe the peer owes nothing, however long that is (RFC 9293, MUST-37).
    @Test func onlyAnUnansweredProbeCountsAsSilence() throws {
        let limits = ConnectionLimits(answerTimeoutNanoseconds: 3 * Self.second)
        let bench = try ConnectionBench.established(peerWindow: 0, limits: limits)
        _ = bench.write([1, 2])
        #expect(bench.drain().isEmpty)

        for seconds: UInt64 in [1, 2, 4, 8] {
            let probe = try #require(bench.drainAtDeadline())
            #expect(probe.nanoseconds == seconds * Self.second)
            #expect(probe.segments == [.init(payload: [1])], "the peer answered every probe before")
            bench.receive(window: 0)
        }

        // The last one before the peer goes away.
        #expect(bench.drainAtDeadline()?.segments == [.init(payload: [1])])
        #expect(bench.drainAtDeadline()?.segments.isEmpty == true)
        #expect(bench.connection.ending == .unanswered)
    }

    @Test func aWindowThatOpensAnswersTheProbe() throws {
        let limits = ConnectionLimits(answerTimeoutNanoseconds: 4 * Self.second)
        let bench = try ConnectionBench.established(peerWindow: 0, limits: limits)
        _ = bench.write([1, 2])
        _ = bench.drain()
        #expect(bench.drainAtDeadline()?.segments == [.init(payload: [1])])

        bench.wait(nanoseconds: 3 * Self.second / 2)
        bench.receive(window: 8000)
        let data = bench.drain()
        #expect(data == [.init(bits: [.acknowledge, .push], payload: [1, 2])])

        // Counted from the probe, the peer would be out of time at the second of these.
        #expect(bench.drainAtDeadline()?.segments == data)
        #expect(bench.drainAtDeadline()?.segments == data)
    }

    @Test func aProbeThatIsTakenMovesTheStream() throws {
        let bench = try ConnectionBench.established(peerWindow: 0)
        _ = bench.write([7, 8])
        bench.close()
        #expect(bench.drain().isEmpty)

        #expect(bench.drainAtDeadline()?.segments == [.init(payload: [7])])
        bench.receive(acknowledging: 1, window: 0)
        #expect(bench.drain().isEmpty)
        #expect(
            bench.drainAtDeadline()?.segments == [.init(bits: [.acknowledge, .push], sequence: 1, payload: [8])])
        bench.receive(acknowledging: 2, window: 0)
        #expect(bench.drain().isEmpty)
        #expect(bench.drainAtDeadline()?.segments == [.init(bits: [.finish, .acknowledge], sequence: 2)])
        bench.receive(acknowledging: 3, window: 0)
        #expect(bench.connection.state == .finishWait2)
    }

    @Test func aClosedWindowNobodyAnswersForEndsTheConnection() throws {
        let bench = try ConnectionBench.established(peerWindow: 0)
        _ = bench.write([1])
        _ = bench.drain()
        var elapsed: UInt64 = 0

        while let step = bench.drainAtDeadline() {
            elapsed += step.nanoseconds
        }

        #expect(elapsed == 123 * Self.second)
        #expect(bench.connection.ending == .unanswered)
    }

    /// The duplicates have the lost segment sent at once, and then there is no room for it.
    @Test func aWindowThatClosesOnALossIsProbed() throws {
        let bench = try ConnectionBench.established()
        _ = bench.write(SampleSegment.data(4380))
        #expect(bench.drain().count == 3)

        for window in [8000, 8000, 8000, 0] {
            bench.receive(window: window)
        }

        #expect(bench.drain().isEmpty)
        let probe = try #require(bench.drainAtDeadline())
        #expect(probe.nanoseconds == Self.second)
        #expect(probe.segments == [Self.sent(0..<1)])

        bench.receive(window: 8000)
        #expect(bench.drain().first == Self.sent(0..<1460))
    }

    /// RFC 9293, 3.8.6.2.1: a window too small to be worth a segment is used in the end.
    @Test func aSmallWindowIsUsedAfterAWait() throws {
        let bench = try ConnectionBench.established()
        bench.receive(window: 100)
        _ = bench.write(SampleSegment.data(1460))
        #expect(bench.drain().isEmpty)

        let retry = try #require(bench.drainAtDeadline())
        #expect(retry.nanoseconds == Self.second)
        #expect(retry.segments == [Self.sent(0..<100)])
    }
}
