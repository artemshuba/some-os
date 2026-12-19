import TCP
import Testing

/// Two connections and a network between them that loses, repeats and delays segments, the same way for
/// the same seed. Time passes only as far as the next thing that happens.
struct NetworkModel {
    /// What the network does to segments, in so many of a thousand.
    struct Faults {
        var lost = 0
        var repeated = 0
        var late = 0
    }

    /// A segment under way.
    private struct Flight {
        let arrival: UInt64
        let order: Int
        let target: Int
        let bytes: [UInt8]
    }

    /// One of the two hosts, and the stream it sends.
    private struct Side {
        var connection: Connection
        let stream: [UInt8]
        var writtenCount = 0
        var received: [UInt8] = []

        /// When it reads next. A host that reads seldom closes its window.
        var nextRead: UInt64 = 0
    }

    /// How long a segment is under way, and how much longer a late one is, in nanoseconds.
    private static let delay: UInt64 = 20_000_000
    private static let lateness = 100_000_000

    /// The longest exchange there should be.
    private static let patience: UInt64 = 3_600_000_000_000

    private let faults: Faults
    private let readInterval: UInt64
    private var random: RandomBytes
    private var sides: [Side]
    private var flights: [Flight] = []
    private var now: UInt64 = 1_000_000_000

    /// How many segments with data the sides have sent.
    private(set) var dataSegmentCount = 0

    /// How many segments the network has lost.
    private(set) var lostCount = 0

    /// How long the exchange took, in nanoseconds.
    var elapsed: UInt64 { now - 1_000_000_000 }

    /// What each side received.
    var received: [[UInt8]] { sides.map(\.received) }

    /// How each side ended.
    var endings: [ConnectionEnding?] { sides.map(\.connection.ending) }

    /// Two hosts that each answer the other's SYN, since the library opens no connection itself. Each
    /// sends its stream and closes.
    init(streams: [[UInt8]], faults: Faults, readInterval: UInt64 = 0, seed: UInt64) throws {
        let limits = try #require(ConnectionLimits(timeWaitNanoseconds: 200_000_000_000))
        let initials: [UInt32] = [.max - 2000, 77]

        self.faults = faults
        self.readInterval = readInterval
        random = RandomBytes(seed: seed)
        sides = try [0, 1].map { index in
            let synchronize = SampleSegment(
                sourcePort: 1 + index, destinationPort: 2 - index, sequence: initials[1 - index], bits: .synchronize,
                window: 5840, options: SampleSegment.maximumSegmentSize(1460))
            return Side(
                connection: Connection(
                    answering: try SegmentHeader(in: synchronize.bytes.span),
                    initialSequence: SequenceNumber(rawValue: initials[index]), limits: limits,
                    buffers: ConnectionBuffers(limits: limits)),
                stream: streams[index])
        }
    }

    /// Runs until both connections are over, or for too long.
    mutating func run() throws {
        while elapsed < Self.patience {
            for index in sides.indices {
                use(index)
                send(index)
            }

            guard sides.contains(where: { !$0.connection.isOver }) else {
                return
            }

            try advance()
        }
    }

    /// Has the host at `index` read and write what it can.
    private mutating func use(_ index: Int) {
        if now >= sides[index].nextRead {
            var output = [UInt8](repeating: 0, count: 2000)
            sides[index].nextRead = now + readInterval

            while true {
                var span = output.mutableSpan

                guard case .bytes(let count) = sides[index].connection.read(into: &span) else {
                    break
                }

                sides[index].received += output.prefix(count)
            }
        }

        let rest = Array(sides[index].stream[sides[index].writtenCount...])

        if case .accepted(let count) = sides[index].connection.write(rest.span) {
            sides[index].writtenCount += count

            if count == rest.count {
                sides[index].connection.close()
            }
        }
    }

    /// Takes what the connection at `index` has to send, and lets the network have it.
    private mutating func send(_ index: Int) {
        while true {
            var output = [UInt8](repeating: 0, count: 1500)
            var span = output.mutableSpan

            guard
                let count = sides[index].connection.nextSegment(into: &span, now: TransportInstant(nanoseconds: now))
            else {
                return
            }

            let bytes = Array(output.prefix(count))
            dataSegmentCount += SampleSegment(reading: bytes).payload.isEmpty ? 0 : 1

            for _ in 0..<(happens(faults.repeated) ? 2 : 1) {
                guard !happens(faults.lost) else {
                    lostCount += 1
                    continue
                }

                let lateness = happens(faults.late) ? UInt64(random.next(below: Self.lateness)) : 0
                flights.append(
                    Flight(
                        arrival: now + Self.delay + lateness, order: flights.last.map { $0.order + 1 } ?? 0,
                        target: 1 - index, bytes: bytes))
            }
        }
    }

    /// Moves on to the next arrival or deadline, and delivers what has arrived by then.
    private mutating func advance() throws {
        let deadlines = sides.compactMap { $0.connection.nextDeadline?.nanoseconds }
        let reads = readInterval == 0 ? [] : sides.map(\.nextRead).filter { $0 > now }
        now = try #require((deadlines + reads + flights.map(\.arrival)).min(), "the exchange stands still")

        let arrived = flights.filter { $0.arrival <= now }.sorted { ($0.arrival, $0.order) < ($1.arrival, $1.order) }
        flights.removeAll { $0.arrival <= now }

        for flight in arrived {
            let header = try SegmentHeader(in: flight.bytes.span)
            _ = sides[flight.target].connection.receive(
                flight.bytes.span.extracting(header.payload), under: header, now: TransportInstant(nanoseconds: now))
        }
    }

    private mutating func happens(_ count: Int) -> Bool {
        random.next(below: 1000) < count
    }
}
