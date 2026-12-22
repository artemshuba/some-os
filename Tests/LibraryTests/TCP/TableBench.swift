import TCP
import Testing

/// A connection table, the hosts that talk to it and a clock that moves only when a test says so.
final class TableBench {
    /// A segment the table had to send.
    struct Sent: Equatable {
        let remoteAddress: UInt32
        let segment: SampleSegment
    }

    static let port = UInt16(SampleSegment.hostPort)

    private(set) var table: ConnectionTable
    private let limits: TableLimits
    /// The number of the last segment that a test took note of.
    var lastSequence: UInt32 = 0

    private(set) var now = TransportInstant(nanoseconds: 1_000_000_000)

    /// A table that listens on ``port``.
    init(
        connection: ConnectionLimits? = ConnectionLimits(), connectionCount: Int = 4, halfOpenCount: Int = 2,
        timeWaitCount: Int = 3
    ) throws {
        let connectionLimits = try #require(connection)
        let secret = HashKey([UInt8](repeating: 7, count: HashKey.byteCount).span)
        limits = try #require(
            TableLimits(
                connection: connectionLimits, connectionCount: connectionCount, halfOpenCount: halfOpenCount,
                timeWaitCount: timeWaitCount))
        table = ConnectionTable(localAddress: 0x0a00_0002, secret: try #require(secret), limits: limits)
        table.listen(on: Self.port, connectionLimit: connectionCount)
    }

    func wait(nanoseconds: UInt64) {
        now = TransportInstant(nanoseconds: now.nanoseconds + nanoseconds)
    }

    /// Gives the table a segment from `address`.
    func receive(_ segment: SampleSegment, from address: UInt32 = 1) throws {
        let bytes = segment.bytes
        let header = try SegmentHeader(in: bytes.span)
        table.receive(bytes.span.extracting(header.payload), under: header, from: address, now: now)
    }

    /// Everything the table has to send now.
    func drain() -> [Sent] {
        var segments: [Sent] = []

        while true {
            var output = [UInt8](repeating: 0xee, count: limits.connection.outputByteCount)
            var span = output.mutableSpan

            guard let sent = table.nextSegment(into: &span, now: now) else {
                return segments
            }

            segments.append(
                Sent(
                    remoteAddress: sent.remoteAddress,
                    segment: SampleSegment(reading: Array(output.prefix(sent.byteCount)))))
        }
    }

    /// Where the next segment goes, or nil when there is none now.
    func nextDestination() -> UInt32? {
        table.nextDestination(now: now)
    }

    /// Takes everything the table has to send now. Returns for each segment whether the way is in doubt.
    func drainDoubts() -> [Bool] {
        var doubts: [Bool] = []
        var output = [UInt8](repeating: 0, count: limits.connection.outputByteCount)
        var span = output.mutableSpan

        while let sent = table.nextSegment(into: &span, now: now) {
            doubts.append(sent.doubtsRoute)
        }

        return doubts
    }

    /// Changes the table through one of its own calls.
    func use<Result>(_ body: (inout ConnectionTable) -> Result) -> Result {
        body(&table)
    }

    /// The connection to `port` that has waited longest.
    func accept(on port: Int = SampleSegment.hostPort) -> ConnectionID? {
        table.accept(on: UInt16(port))
    }

    /// The next accepted connection that something has happened to.
    func nextChange() -> ConnectionID? {
        table.nextChange()
    }

    /// Reads what there is, or returns nil when that is nothing.
    func read(_ id: ConnectionID) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: 10_000)
        var span = output.mutableSpan

        guard case .bytes(let count) = table.read(from: id, into: &span) else {
            return nil
        }

        return Array(output.prefix(count))
    }

    func write(_ bytes: [UInt8], to id: ConnectionID) -> WriteOutcome {
        table.write(bytes.span, to: id)
    }
}
