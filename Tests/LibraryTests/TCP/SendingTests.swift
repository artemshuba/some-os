import TCP
import Testing

struct SendingTests {
    private static let full = ConnectionBench.segmentByteCount

    /// The segment with the bytes of `range` of a stream.
    private static func sent(_ range: Range<Int>, isLast: Bool = false) -> ConnectionBench.Sent {
        .init(
            bits: isLast ? [.acknowledge, .push] : .acknowledge, sequence: range.lowerBound,
            payload: SampleSegment.data(range.count, from: range.lowerBound))
    }

    @Test func bytesAreKeptUntilThePeerHasThem() throws {
        let bench = try ConnectionBench.established()
        #expect(bench.write(SampleSegment.data(10)) == .accepted(10))

        #expect(bench.drain() == [Self.sent(0..<10, isLast: true)])
        #expect(bench.connection.writableByteCount == ConnectionBench.capacity - 10, "sending frees nothing")

        bench.receive(acknowledging: 4)
        #expect(bench.connection.writableByteCount == ConnectionBench.capacity - 6)
        bench.receive(acknowledging: 10)
        #expect(bench.connection.writableByteCount == ConnectionBench.capacity)
        #expect(bench.drain().isEmpty)
    }

    @Test func aWriteTakesWhatThereIsRoomFor() throws {
        let bench = try ConnectionBench.established()

        #expect(bench.write(SampleSegment.data(6000)) == .accepted(6000))
        #expect(bench.write(SampleSegment.data(6000, from: 6000)) == .accepted(144))
        #expect(bench.write([1]) == .accepted(0))
    }

    @Test func aShortSegmentWaitsWhileDataIsUnderWay() throws {
        let bench = try ConnectionBench.established()
        _ = bench.write(SampleSegment.data(3000))

        #expect(bench.drain() == [Self.sent(0..<1460), Self.sent(1460..<2920)])

        bench.receive(acknowledging: 1460)
        #expect(bench.drain().isEmpty)

        bench.receive(acknowledging: 2920)
        #expect(bench.drain() == [Self.sent(2920..<3000, isLast: true)])
    }

    @Test func aShortSegmentGoesAtOnceWhenAsked() throws {
        let bench = try ConnectionBench.established()
        bench.sendSmallSegmentsAtOnce()

        _ = bench.write(SampleSegment.data(2))
        #expect(bench.drain() == [Self.sent(0..<2, isLast: true)])
        _ = bench.write(SampleSegment.data(2, from: 2))
        #expect(bench.drain() == [Self.sent(2..<4, isLast: true)])
    }

    @Test func thePeersWindowIsNotExceeded() throws {
        let bench = try ConnectionBench.established(peerWindow: 2000)
        _ = bench.write(SampleSegment.data(3000))

        #expect(bench.drain() == [Self.sent(0..<1460)], "the 540 bytes left are not worth a segment")

        bench.receive(acknowledging: 1460, window: 2000)
        #expect(bench.drain() == [Self.sent(1460..<2920)])
    }

    @Test func aClosedWindowStopsTheStreamUntilItOpens() throws {
        let bench = try ConnectionBench.established(peerWindow: 1460)
        _ = bench.write(SampleSegment.data(1500))
        #expect(bench.drain() == [Self.sent(0..<1460)])

        bench.receive(acknowledging: 1460, window: 0)
        #expect(bench.drain().isEmpty)

        bench.receive(acknowledging: 1460, window: 1460)
        #expect(bench.drain() == [Self.sent(1460..<1500, isLast: true)])
    }

    @Test func aWindowThatThePeerTakesBackStopsTheStream() throws {
        let bench = try ConnectionBench.established()
        _ = bench.write(SampleSegment.data(4380))
        #expect(bench.drain().count == 3)

        bench.receive(acknowledging: 1460, window: 100)
        _ = bench.write(SampleSegment.data(1460, from: 4380))
        #expect(bench.drain().isEmpty)

        bench.receive(acknowledging: 4380, window: 1460)
        #expect(bench.drain() == [Self.sent(4380..<5840, isLast: true)])
    }

    @Test func aLateSegmentDoesNotBringAnOldWindowBack() throws {
        let bench = try ConnectionBench.established(peerWindow: 800)

        bench.receive(at: 100, window: 500)
        bench.receive(at: 0, window: 800, [1])
        _ = bench.write(SampleSegment.data(700))

        #expect(bench.drain().map(\.payload.count) == [500])
    }

    @Test(arguments: [
        (SampleSegment.maximumSegmentSize(1000), 1000), (SampleSegment.maximumSegmentSize(9000), 1460), ([], 536),
        (SampleSegment.maximumSegmentSize(0), 536), (SampleSegment.maximumSegmentSize(1), 28),
        (SampleSegment.maximumSegmentSize(27), 28), (SampleSegment.maximumSegmentSize(29), 29),
    ])
    func segmentsFitThePeerButAreNeverTiny(options: [UInt8], byteCount: Int) throws {
        let bench = try ConnectionBench.established(options: options)
        _ = bench.write(SampleSegment.data(3000))

        #expect(bench.drain().first == Self.sent(0..<byteCount))
    }
}
