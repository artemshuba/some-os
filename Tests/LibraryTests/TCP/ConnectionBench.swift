import TCP
import Testing

/// A connection, the peer that opened it and a clock that moves only when a test says so.
///
/// Tests count from the first byte of data each way: a side's SYN is at -1.
final class ConnectionBench {
    /// A segment the connection had for its peer.
    struct Sent: Equatable {
        var bits: SampleSegment.Bits = .acknowledge
        var sequence = 0
        var acknowledgment = 0
        var window = ConnectionBench.window
        var options: [UInt8] = []
        var payload: [UInt8] = []
    }

    /// The window of a connection with nothing to read, and the room behind it.
    static let window = 5840
    static let capacity = 6144

    /// The most data in one segment.
    static let segmentByteCount = 1460

    /// How long the acknowledgment of a single segment waits, and a closed connection.
    static let acknowledgmentDelay: UInt64 = 200_000_000
    static let timeWait: UInt64 = 60_000_000_000

    /// How long the first answer is waited for.
    static let second: UInt64 = 1_000_000_000

    /// The numbers of the two SYNs, close enough to the last number that any exchange passes it.
    static let hostInitial: UInt32 = .max - 3
    static let peerInitial: UInt32 = .max - 5

    /// What fills the output before each call, so that a byte left unwritten shows.
    private static let filler: UInt8 = 0xee

    private(set) var connection: Connection
    private let limits: ConnectionLimits

    /// The time the connection is told.
    private(set) var now = TransportInstant(nanoseconds: 7_000_000_000)

    /// How long until the connection wants to be called, or nil when it does not.
    var nanosecondsToDeadline: UInt64? {
        connection.nextDeadline.map { $0.nanoseconds - now.nanoseconds }
    }

    /// A connection whose peer has sent a SYN with this window and these options.
    init(
        peerWindow: Int = 8000, options: [UInt8] = SampleSegment.maximumSegmentSize(segmentByteCount),
        synchronizePayload: [UInt8] = [], limits: ConnectionLimits? = ConnectionLimits()
    ) throws {
        let segment = SampleSegment(
            sequence: Self.peerInitial, bits: .synchronize, window: peerWindow, options: options,
            payload: synchronizePayload)
        let checkedLimits = try #require(limits)
        self.limits = checkedLimits
        connection = Connection(
            answering: try SegmentHeader(in: segment.bytes.span),
            initialSequence: SequenceNumber(rawValue: Self.hostInitial), limits: checkedLimits,
            buffers: ConnectionBuffers(limits: checkedLimits))
    }

    /// A connection that both sides know of.
    static func established(
        peerWindow: Int = 8000, options: [UInt8] = SampleSegment.maximumSegmentSize(segmentByteCount),
        limits: ConnectionLimits? = ConnectionLimits()
    ) throws -> ConnectionBench {
        let bench = try ConnectionBench(peerWindow: peerWindow, options: options, limits: limits)
        #expect(bench.drain().count == 1, "the answer to the SYN")
        #expect(bench.receive(window: peerWindow) == .accepted)
        #expect(bench.connection.state == .established)
        return bench
    }

    /// Moves the clock on.
    func wait(nanoseconds: UInt64) {
        now = TransportInstant(nanoseconds: now.nanoseconds + nanoseconds)
    }

    /// Moves the clock to the moment the connection waits for. Returns how long that took and what the
    /// connection has to send then, or nil when it waits for nothing.
    func drainAtDeadline() -> (nanoseconds: UInt64, segments: [Sent])? {
        guard let nanoseconds = nanosecondsToDeadline else {
            return nil
        }

        wait(nanoseconds: nanoseconds - 1)
        #expect(drain().isEmpty, "nothing goes early")
        wait(nanoseconds: 1)

        return (nanoseconds, drain())
    }

    /// Gives the connection a segment from its peer.
    @discardableResult
    func receive(
        _ bits: SampleSegment.Bits = .acknowledge, at sequence: Int = 0, acknowledging acknowledgment: Int = 0,
        window: Int = 8000, _ payload: [UInt8] = []
    ) -> SegmentOutcome {
        let segment = SampleSegment(
            sequence: Self.peerInitial &+ UInt32(truncatingIfNeeded: sequence + 1),
            acknowledgment: Self.hostInitial &+ UInt32(truncatingIfNeeded: acknowledgment + 1), bits: bits,
            window: window, payload: payload)
        return receive(bytes: segment.bytes)
    }

    /// Gives the connection the first data of its peer.
    @discardableResult
    func receive(_ payload: [UInt8]) -> SegmentOutcome {
        receive(.acknowledge, payload)
    }

    /// Gives the connection whatever `bytes` are.
    func receive(bytes: [UInt8]) -> SegmentOutcome {
        do throws(SegmentError) {
            let header = try SegmentHeader(in: bytes.span)
            return connection.receive(bytes.span.extracting(header.payload), under: header, now: now)
        } catch {
            return .dropped
        }
    }

    /// Everything the connection has to send now, as its owner would take it.
    func drain() -> [Sent] {
        var segments: [Sent] = []

        while let segment = nextSegment() {
            segments.append(segment)
        }

        return segments
    }

    func write(_ bytes: [UInt8]) -> WriteOutcome {
        connection.write(bytes.span)
    }

    /// Reads at most `count` bytes, or returns nil when there are none.
    func read(_ count: Int = capacity) -> [UInt8]? {
        var output = [UInt8](repeating: Self.filler, count: count)
        guard case .bytes(let byteCount) = read(into: &output) else {
            return nil
        }

        return Array(output.prefix(byteCount))
    }

    /// What a read says when there are no bytes. Takes one if there are.
    func readOutcome() -> ReadOutcome {
        var output: [UInt8] = [0]
        return read(into: &output)
    }

    func close() {
        connection.close()
    }

    func abort() {
        connection.abort()
    }

    func sendSmallSegmentsAtOnce() {
        connection.delaysSmallSegments = false
    }

    private func read(into output: inout [UInt8]) -> ReadOutcome {
        var span = output.mutableSpan
        return connection.read(into: &span)
    }

    private func nextSegment() -> Sent? {
        var output = [UInt8](repeating: Self.filler, count: limits.outputByteCount)
        var span = output.mutableSpan

        guard let byteCount = connection.nextSegment(into: &span, now: now) else {
            return nil
        }

        let segment = SampleSegment(reading: Array(output.prefix(byteCount)))
        #expect(segment.sourcePort == SampleSegment.hostPort)
        #expect(segment.destinationPort == SampleSegment.peerPort)
        #expect(segment.checksum == 0, "the layer below fills it in")
        #expect(segment.bits.contains(.acknowledge), "a connection always knows its peer's number")

        return Sent(
            bits: segment.bits, sequence: Self.place(segment.sequence, after: Self.hostInitial),
            acknowledgment: Self.place(segment.acknowledgment, after: Self.peerInitial), window: segment.window,
            options: segment.options, payload: segment.payload)
    }

    /// Where `number` lies counted from the one after `initial`.
    private static func place(_ number: UInt32, after initial: UInt32) -> Int {
        Int(Int32(bitPattern: number &- initial &- 1))
    }
}
