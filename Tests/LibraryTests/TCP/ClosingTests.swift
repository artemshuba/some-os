import TCP
import Testing

struct ClosingTests {
    private static let finish: SampleSegment.Bits = [.finish, .acknowledge]

    /// A connection in which this side closed first, and the peer knows.
    private static func halfClosed() throws -> ConnectionBench {
        let bench = try ConnectionBench.established()
        bench.close()
        #expect(bench.connection.state == .finishWait1)
        #expect(bench.drain() == [.init(bits: finish)])
        bench.receive(acknowledging: 1)
        #expect(bench.connection.state == .finishWait2)
        return bench
    }

    /// A connection that this side closed first and then the peer.
    private static func waiting() throws -> ConnectionBench {
        let bench = try halfClosed()
        bench.receive(finish, acknowledging: 1)
        #expect(bench.connection.state == .timeWait)
        #expect(bench.drain() == [.init(sequence: 1, acknowledgment: 1, window: ConnectionBench.window - 1)])
        return bench
    }

    @Test func aConnectionThisSideClosesWaitsForLateSegments() throws {
        let bench = try Self.waiting()

        #expect(bench.nanosecondsToDeadline == ConnectionBench.timeWait)
        bench.wait(nanoseconds: ConnectionBench.timeWait - 1)
        #expect(bench.drain().isEmpty)
        #expect(!bench.connection.isOver)

        bench.wait(nanoseconds: 1)
        #expect(bench.drain().isEmpty)
        #expect(bench.connection.isOver)
        #expect(bench.connection.ending == .finished)
        #expect(bench.nanosecondsToDeadline == nil)
    }

    @Test func aPeerThatClosedMayStillBeWrittenTo() throws {
        let bench = try ConnectionBench.established()
        bench.receive(Self.finish, [1, 2])

        #expect(bench.connection.state == .closeWait)
        #expect(bench.drain() == [.init(acknowledgment: 3, window: ConnectionBench.window - 3)])
        #expect(bench.read() == [1, 2])
        #expect(bench.readOutcome() == .finished)

        #expect(bench.write([9]) == .accepted(1))
        bench.close()
        #expect(bench.connection.state == .lastAcknowledgment)
        #expect(bench.write([9]) == .refused)
        let last = bench.drain()
        #expect(last.map(\.bits) == [[.finish, .push, .acknowledge]], "the data and the end go together")
        #expect(last.map(\.payload) == [[9]])

        bench.receive(at: 3, acknowledging: 1)
        #expect(bench.connection.state == .lastAcknowledgment, "the byte arrived, the end did not")
        bench.receive(at: 3, acknowledging: 2)
        #expect(bench.connection.isOver)
        #expect(bench.connection.ending == .finished)
        #expect(bench.readOutcome() == .finished)
    }

    @Test func aPeerMayStillSendToASideThatClosed() throws {
        let bench = try Self.halfClosed()
        bench.receive(acknowledging: 1, [1, 2, 3])

        #expect(bench.read() == [1, 2, 3])
        bench.receive(Self.finish, at: 3, acknowledging: 1, [4])
        #expect(bench.connection.state == .timeWait)
        #expect(bench.read() == [4])
        #expect(bench.readOutcome() == .finished)
    }

    @Test func endsThatCrossEachWaitForAnAcknowledgment() throws {
        let bench = try ConnectionBench.established()
        bench.close()
        _ = bench.drain()

        bench.receive(Self.finish)
        #expect(bench.connection.state == .closing)
        #expect(bench.drain() == [.init(sequence: 1, acknowledgment: 1, window: ConnectionBench.window - 1)])

        bench.receive(at: 1, acknowledging: 1)
        #expect(bench.connection.state == .timeWait)
    }

    @Test func anEndThatAcknowledgesTheOtherSkipsAState() throws {
        let bench = try ConnectionBench.established()
        bench.close()
        _ = bench.drain()

        bench.receive(Self.finish, acknowledging: 1)
        #expect(bench.connection.state == .timeWait)
    }

    @Test func aRepeatedEndIsAnsweredAndWaitedForAgain() throws {
        let bench = try Self.waiting()

        for _ in 0..<3 {
            bench.wait(nanoseconds: 1_000_000)
            #expect(bench.receive(Self.finish, acknowledging: 1) == .dropped)
            #expect(bench.drain() == [.init(sequence: 1, acknowledgment: 1, window: ConnectionBench.window - 1)])
            #expect(bench.nanosecondsToDeadline == ConnectionBench.timeWait)
        }
    }

    @Test func onlyThePeersActualEndRestartsTimeWait() throws {
        let bench = try Self.waiting()
        bench.wait(nanoseconds: ConnectionBench.second)
        bench.receive(Self.finish, at: -1, acknowledging: 1)
        _ = bench.drain()
        #expect(bench.nanosecondsToDeadline == ConnectionBench.timeWait - ConnectionBench.second)
    }

    @Test func anEndAtExpiryCannotRestartTimeWait() throws {
        let bench = try Self.waiting()
        bench.wait(nanoseconds: ConnectionBench.timeWait)
        bench.receive(Self.finish, acknowledging: 1)
        _ = bench.drain()
        #expect(bench.connection.isOver)
        #expect(bench.connection.ending == .finished)
        #expect(bench.connection.nextDeadline == nil)
    }

    @Test func anEndPastAGapWaitsForWhatIsMissing() throws {
        let bench = try ConnectionBench.established()
        bench.receive(Self.finish, at: 2, [3])

        #expect(bench.connection.state == .established)
        #expect(bench.readOutcome() == .empty)
        bench.receive([1, 2])
        #expect(bench.connection.state == .closeWait, "the end came before")
        #expect(bench.drain() == [.init(acknowledgment: 4, window: ConnectionBench.window - 4)])
        #expect(bench.read() == [1, 2, 3])
    }

    @Test func theEndTakesAPlaceInThePeersWindow() throws {
        let bench = try ConnectionBench.established(peerWindow: 5)
        _ = bench.write([1, 2, 3, 4, 5])
        bench.close()

        #expect(bench.drain() == [.init(bits: [.acknowledge, .push], payload: [1, 2, 3, 4, 5])])
        bench.receive(acknowledging: 5, window: 5)
        #expect(bench.drain() == [.init(bits: Self.finish, sequence: 5)])
    }

    @Test func aLastShortSegmentDoesNotWait() throws {
        let bench = try ConnectionBench.established()
        _ = bench.write(SampleSegment.data(1461))
        bench.close()

        let segments = bench.drain()
        #expect(segments.map(\.payload.count) == [1460, 1])
        #expect(segments.last?.bits == [.finish, .push, .acknowledge])
    }

    @Test func dataPastThePeersEndIsIgnored() throws {
        let bench = try ConnectionBench.established()
        bench.receive(Self.finish)
        _ = bench.drain()

        bench.receive(at: 1, [1, 2, 3])
        #expect(bench.drain().isEmpty)
        #expect(bench.readOutcome() == .finished)
    }

    // MARK: - Resets

    @Test func aResetLosesWhatWasNotRead() throws {
        let bench = try ConnectionBench.established()
        bench.receive([1, 2, 3])
        bench.receive(.reset, at: 3)

        #expect(bench.connection.isOver)
        #expect(bench.connection.ending == .reset)
        #expect(bench.readOutcome() == .broken)
        #expect(bench.write([1]) == .refused)
        #expect(bench.drain().isEmpty)
        #expect(bench.nanosecondsToDeadline == nil)
    }

    /// The case of gVisor's `TestTimeWaitReset` (Apache License 2.0).
    @Test func aResetEndsTheWait() throws {
        let bench = try Self.waiting()
        bench.receive(.reset, at: 1)

        #expect(bench.connection.isOver)
        #expect(bench.connection.ending == .finished)
        guard case .refused = bench.receive(at: 1, acknowledging: 1) else {
            Issue.record("a closed connection refuses segments")
            return
        }
    }

    @Test func givingUpTellsThePeer() throws {
        let opening = try ConnectionBench()
        let open = try ConnectionBench.established()
        let halfClosed = try Self.halfClosed()
        let closedByPeer = try ConnectionBench.established()
        closedByPeer.receive(Self.finish)
        _ = closedByPeer.drain()

        let cases = [(opening, -1, 0), (open, 0, 0), (halfClosed, 1, 0), (closedByPeer, 0, 1)]

        for (bench, sequence, acknowledgment) in cases {
            bench.abort()
            #expect(!bench.connection.isOver)

            let reset = ConnectionBench.Sent(
                bits: [.reset, .acknowledge], sequence: sequence, acknowledgment: acknowledgment, window: 0)
            #expect(bench.drain() == [reset])
            #expect(bench.connection.isOver)
            #expect(bench.connection.ending == .aborted)
            #expect(bench.readOutcome() == .broken)
        }
    }

    @Test func givingUpWhatBothSidesClosedSaysNothing() throws {
        let bench = try Self.waiting()
        bench.abort()

        #expect(bench.drain().isEmpty)
        #expect(bench.connection.isOver)
    }
}
