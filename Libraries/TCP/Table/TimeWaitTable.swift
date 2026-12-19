/// Connections that both sides have closed, remembered without their buffers until no segment of
/// theirs can be under way (RFC 9293, 3.4.2 and 3.6).
///
/// When there is no room, the one that has waited longest makes it.
struct TimeWaitTable {
    /// What a segment of a remembered connection asks for.
    enum Reply: Equatable {
        /// Nothing.
        case none

        /// This answer.
        case answer(SegmentHeader)

        /// A new connection between the same ends. The old one would have sent `last` next.
        case open(last: SequenceNumber)
    }

    /// A remembered connection.
    private struct Record {
        let key: ConnectionKey

        /// The number this side would send next.
        let next: SequenceNumber

        /// The number the peer would send next.
        let expected: SequenceNumber
    }

    private let waitNanoseconds: UInt64
    private let window: UInt16

    /// The records. One whose slot is free is left as it was.
    private var records: [Record]

    /// The slots that have held a record and are free again.
    private var freeSlots: [Int32] = []

    private let slotCount: Int
    private var index: KeyIndex
    private var deadlines: DeadlineQueue

    /// How many connections were forgotten early to make room.
    private(set) var evictionCount = 0

    /// When the next connection may be forgotten, or nil when none is remembered.
    var nextDeadline: TransportInstant? { deadlines.first?.deadline }

    /// A table that remembers no connection yet.
    init(limits: TableLimits, secret: HashKey, localAddress: UInt32) {
        slotCount = limits.timeWaitCount
        waitNanoseconds = limits.connection.timeWaitNanoseconds
        window = UInt16(limits.connection.windowByteCount)
        index = KeyIndex(slotCount: slotCount, secret: secret, localAddress: localAddress)
        deadlines = DeadlineQueue(slotCount: slotCount)
        records = []
        records.reserveCapacity(slotCount)
        freeSlots.reserveCapacity(slotCount)
    }

    /// Remembers the connection `key` until `end`, with the numbers that would come next each way.
    mutating func insert(
        _ key: ConnectionKey, next: SequenceNumber, expected: SequenceNumber, until end: TransportInstant
    ) {
        if freeSlots.isEmpty, records.count == slotCount, let oldest = deadlines.first {
            evictionCount += 1
            remove(Int(oldest.slot))
        }

        let record = Record(key: key, next: next, expected: expected)
        let slot: Int

        if let free = freeSlots.popLast() {
            slot = Int(free)
            records[slot] = record
        } else {
            slot = records.count
            records.append(record)
        }

        index.insert(slot, for: key)
        deadlines.set(end, for: slot)
    }

    /// Takes a segment of the connection `key`, or returns nil when that is not remembered.
    mutating func receive(_ header: SegmentHeader, of key: ConnectionKey, now: TransportInstant) -> Reply? {
        // The owner drains the receive batch before polling the timer at the same instant.
        expire(now: now)
        guard let slot = slot(of: key) else {
            return nil
        }

        let record = records[slot]

        if header.flags.contains(.reset) {
            if header.sequence == record.expected {
                remove(slot)
            }

            return Reply.none
        }

        // A number past the old stream cannot be a late segment's (RFC 9293, MAY-2).
        if header.opensConnection, header.sequence.offset(from: record.expected) >= 0 {
            return .open(last: record.next)
        }

        // Two sides that answer each other's bare acknowledgments would never stop.
        guard header.sequenceCount > 0 else {
            return Reply.none
        }

        // The peer did not get the acknowledgment of its FIN, and has to be answered as long again.
        if header.flags.contains(.finish), header.sequence.advanced(by: header.sequenceCount) == record.expected {
            deadlines.set(now.advanced(byNanoseconds: waitNanoseconds), for: slot)
        }

        return .answer(
            SegmentHeader(
                from: key.localPort, to: key.remote.port, sequence: record.next, acknowledgment: record.expected,
                window: window))
    }

    /// Forgets the connection `key`, if it is remembered.
    mutating func remove(_ key: ConnectionKey) {
        if let slot = slot(of: key) {
            remove(slot)
        }
    }

    /// Forgets the connections that have waited long enough.
    mutating func expire(now: TransportInstant) {
        while let first = deadlines.first, first.deadline <= now {
            remove(Int(first.slot))
        }
    }

    private func slot(of key: ConnectionKey) -> Int? {
        index.slot(of: key) { records[$0].key == key }
    }

    private mutating func remove(_ slot: Int) {
        index.remove(slot, for: records[slot].key)
        deadlines.set(nil, for: slot)
        freeSlots.append(Int32(slot))
    }
}
