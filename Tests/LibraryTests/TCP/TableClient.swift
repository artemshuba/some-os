import TCP
import Testing

/// A host that opens one connection to a ``TableBench``. Its numbers count from the first byte each way.
struct TableClient {
    let bench: TableBench
    let address: UInt32
    let port: Int
    var initial: UInt32 = 1_000

    /// The number of the table's SYN, once it has come.
    var hostInitial: UInt32 = 0

    init(_ bench: TableBench, address: UInt32 = 1, port: Int = 50_000) {
        self.bench = bench
        self.address = address
        self.port = port
    }

    func send(
        _ bits: SampleSegment.Bits = .acknowledge, at sequence: Int = 0, acknowledging acknowledgment: Int = 0,
        _ payload: [UInt8] = []
    ) throws {
        try bench.receive(
            SampleSegment(
                sourcePort: port, sequence: initial &+ UInt32(truncatingIfNeeded: sequence + 1),
                acknowledgment: bits.contains(.acknowledge)
                    ? hostInitial &+ UInt32(truncatingIfNeeded: acknowledgment + 1) : 0,
                bits: bits, window: 8000, options: bits.contains(.synchronize) ? [2, 4, 5, 180] : [],
                payload: payload),
            from: address)
    }

    /// Sends a SYN. Returns whether it was answered with one.
    mutating func synchronize() throws -> Bool {
        try send(.synchronize, at: -1)

        guard let answer = received().first(where: { $0.bits == [.synchronize, .acknowledge] }) else {
            return false
        }

        hostInitial = answer.sequence
        return true
    }

    /// Opens the connection. Returns its name.
    mutating func connect() throws -> ConnectionID {
        #expect(try synchronize())
        try send()
        let id = bench.nextChange()
        return try #require(id)
    }

    /// What the table sends to this host now. What it has for others is lost.
    func received() -> [SampleSegment] {
        bench.drain().filter { $0.remoteAddress == address && $0.segment.destinationPort == port }.map(\.segment)
    }
}
