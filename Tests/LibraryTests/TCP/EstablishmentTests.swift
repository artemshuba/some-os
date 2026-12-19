import TCP
import Testing

struct EstablishmentTests {
    private static let answer = ConnectionBench.Sent(
        bits: [.synchronize, .acknowledge], sequence: -1, acknowledgment: 0,
        options: SampleSegment.maximumSegmentSize(ConnectionBench.segmentByteCount))

    @Test func aSynchronizeIsAnsweredWithOne() throws {
        let bench = try ConnectionBench()

        #expect(bench.connection.state == .synchronizeReceived)
        #expect(bench.connection.localPort == 8_080)
        #expect(bench.connection.remotePort == 50_000)
        #expect(bench.drain() == [Self.answer])
        #expect(bench.drain().isEmpty, "the answer goes once")
        #expect(bench.write([1]) == .refused, "there is nobody to write to yet")
    }

    /// The cases of gVisor's `TestAcceptableAckInSynRcvd` (Apache License 2.0).
    @Test(arguments: [-1, 0, 1])
    func onlyTheAcknowledgmentOfTheAnswerEstablishes(acknowledgment: Int) throws {
        let bench = try ConnectionBench()
        _ = bench.drain()

        let outcome = bench.receive(acknowledging: acknowledgment)

        if acknowledgment == 0 {
            #expect(outcome == .accepted)
            #expect(bench.connection.state == .established)
        } else {
            guard case .refused(let reset) = outcome else {
                Issue.record("expected a reset, got \(outcome)")
                return
            }

            #expect(reset.flags == .reset)
            #expect(reset.sequence.offset(from: .init(rawValue: ConnectionBench.hostInitial)) == acknowledgment + 1)
            #expect(bench.connection.state == .synchronizeReceived, "the true peer may still answer")
        }

        #expect(bench.drain().isEmpty)
    }

    @Test(
        arguments: [
            .acknowledge, [.synchronize, .acknowledge], [.synchronize, .reset], [],
        ] as [SampleSegment.Bits])
    func nothingButASynchronizeOpensAConnection(bits: SampleSegment.Bits) throws {
        let header = try SegmentHeader(in: SampleSegment(bits: bits).bytes.span)
        let limits = try #require(ConnectionLimits())

        #expect(Connection(answering: header, initialSequence: SequenceNumber(rawValue: 1), limits: limits) == nil)
    }

    @Test func aRepeatedSynchronizeIsAnsweredAgain() throws {
        let bench = try ConnectionBench()
        _ = bench.drain()

        #expect(bench.receive(.synchronize, at: -1) == .dropped)
        #expect(bench.drain() == [Self.answer])
    }

    @Test func anAcknowledgmentCountsWhileTheAnswerWaitsToGoAgain() throws {
        let bench = try ConnectionBench()
        _ = bench.drain()
        bench.receive(.synchronize, at: -1)

        #expect(bench.receive() == .accepted)
        #expect(bench.connection.state == .established)
        #expect(bench.drain().isEmpty)
    }

    @Test func dataThatComesWithTheSynchronizeIsLeftToBeSentAgain() throws {
        let bench = try ConnectionBench(synchronizePayload: [1, 2, 3])

        #expect(bench.drain() == [Self.answer], "only the SYN is acknowledged")
        #expect(bench.receive([.acknowledge], [1, 2, 3]) == .accepted)
        #expect(bench.connection.state == .established)
        #expect(bench.read() == [1, 2, 3])
    }

    @Test func aResetEndsAConnectionThatIsNotEstablished() throws {
        let bench = try ConnectionBench()
        _ = bench.drain()

        #expect(bench.receive(.reset) == .accepted)
        #expect(bench.connection.isOver)
        #expect(bench.connection.ending == .reset)

        // gVisor's `TestTCPSynRcvdReset`: what comes after belongs to no connection.
        guard case .refused = bench.receive() else {
            Issue.record("a closed connection refuses segments")
            return
        }
    }

    @Test func anotherSynchronizeEndsAConnectionThatIsNotEstablished() throws {
        let bench = try ConnectionBench()
        _ = bench.drain()

        #expect(bench.receive(.synchronize, at: 100) == .accepted)
        #expect(bench.connection.isOver)
        #expect(bench.drain().isEmpty)
    }

    @Test func aCloseWaitsForThePeersAnswer() throws {
        let bench = try ConnectionBench()
        _ = bench.drain()
        bench.close()

        #expect(bench.drain().isEmpty)
        bench.receive()
        #expect(bench.connection.state == .finishWait1)
        #expect(bench.drain() == [.init(bits: [.finish, .acknowledge])])
    }
}
