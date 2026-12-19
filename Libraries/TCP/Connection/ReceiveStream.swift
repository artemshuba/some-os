/// The peer's bytes on their way to this side's reader: what has come, what the peer has been told,
/// and what it still has to be told (RFC 9293, 3.3.1, "Receive Sequence Variables").
struct ReceiveStream {
    /// When the peer has to hear what has come.
    private enum Duty: Equatable {
        /// It knows.
        case none

        /// At this moment, unless something else goes there before.
        case later(TransportInstant)

        /// At once.
        case now
    }

    /// How many segments with data one acknowledgment answers (RFC 9293, SHLD-19).
    private static let segmentsPerAcknowledgment = 2

    /// How much less than a full segment is worth telling the peer about: half the room there is
    /// (RFC 9293, 3.8.6.2.2, `Fr`).
    private static let worthwhileRoomDivisor = 2

    /// How many times its window a peer has to gain before it is told without having sent.
    private static let worthwhileWindowFactor = 2

    /// How long to wait between two acknowledgments of segments that do not fit the connection, in
    /// nanoseconds. Two sides that each find the other's acknowledgment wrong would answer for ever
    /// (RFC 5961, 7).
    private static let challengeIntervalNanoseconds: UInt64 = 500_000_000

    private let limits: ConnectionLimits

    /// The bytes that have come and have not been read.
    private var queue: ByteQueue

    /// The next number expected, `RCV.NXT`.
    private(set) var next: SequenceNumber

    /// The first number past the window the peer has been offered, `RCV.NXT` + `RCV.WND`. It never goes
    /// back, so what the peer has sent by it is never refused for lack of room.
    private var windowEnd: SequenceNumber

    private var duty = Duty.none

    /// How many segments with data have come since the last acknowledgment.
    private var unacknowledgedSegmentCount = 0

    /// When the next acknowledgment of a segment that does not fit may go.
    private var nextChallenge = TransportInstant(nanoseconds: 0)

    /// Whether the peer's FIN has come, after all its data.
    private(set) var isFinished = false

    /// Whether everything that has come has been read.
    var isEmpty: Bool { queue.count == 0 }

    /// How many bytes the peer may still send, `RCV.WND`.
    var window: Int { windowEnd.offset(from: next) }

    /// When an acknowledgment that waits has to go, or nil when none does.
    var deadline: TransportInstant? {
        if case .later(let instant) = duty { instant } else { nil }
    }

    /// Where the window would end if the peer were told of it now.
    private var offeredEnd: SequenceNumber {
        let offered = next.advanced(by: min(queue.freeCount, limits.windowByteCount))
        let worthwhile = min(limits.segmentByteCount, limits.receiveCapacity / Self.worthwhileRoomDivisor)

        return offered.offset(from: windowEnd) >= worthwhile ? offered : windowEnd
    }

    /// The stream that the SYN at `initial` starts.
    init(initial: SequenceNumber, limits: ConnectionLimits) {
        self.limits = limits
        queue = ByteQueue(capacity: limits.receiveCapacity)
        next = initial.advanced(by: 1)
        windowEnd = next.advanced(by: limits.windowByteCount)
    }

    // MARK: - Receiving

    /// Whether any part of the segment lies in the window (RFC 9293, table 6).
    ///
    /// At a closed window, a segment at the expected number counts too, for what it says besides its
    /// data (RFC 9293, 3.10.7.4). So does one without data right at the window's end, which the table
    /// refuses: a peer that has filled the window acknowledges from there, and while any of that is
    /// lost, nothing else says what it has.
    func isAcceptable(_ header: SegmentHeader) -> Bool {
        let start = header.sequence.offset(from: next)
        let last = start + max(header.sequenceCount, 1) - 1
        let onlyAcknowledges = header.sequenceCount == 0 && !header.flags.contains(.reset)

        return start == 0 || start < window && last >= 0 || start == window && onlyAcknowledges
    }

    /// Takes the data and the FIN of a segment, as far as they are the next expected and in the window.
    /// Returns whether the FIN was among that.
    ///
    /// - Precondition: ``isAcceptable(_:)`` says yes.
    mutating func receive(_ payload: Span<UInt8>, under header: SegmentHeader, now: TransportInstant) -> Bool {
        let finishes = header.flags.contains(.finish)

        guard !payload.isEmpty || finishes else {
            return false
        }

        let knownCount = next.offset(from: header.sequence)

        // Something before this segment is missing, and the peer has to hear at once what
        // (RFC 5681, 4.2).
        guard knownCount >= 0 else {
            duty = .now
            return false
        }

        let start = min(knownCount, payload.count)
        let end = min(payload.count, start + window)

        if start < end {
            // The window is never larger than the room behind it.
            next = next.advanced(by: queue.append(payload.extracting(start..<end)))
            noteData(now: now)
        }

        let isComplete = next == header.sequence.advanced(by: payload.count)

        guard finishes, isComplete, window > 0 else {
            // The peer sent what it was not offered.
            if end < payload.count || finishes {
                duty = .now
            }

            return false
        }

        next = next.advanced(by: 1)
        isFinished = true
        duty = .now

        return true
    }

    /// Has the peer told where the stream stands, because it sent a segment that does not fit.
    ///
    /// The answer to a segment that only acknowledges is held back when one went a moment ago. One that
    /// takes numbers is sent again until it is answered, so its sender sets the pace.
    mutating func challenge(_ header: SegmentHeader, now: TransportInstant) {
        let isRepeated = header.sequenceCount > 0 && header.flags.isDisjoint(with: [.synchronize, .reset])

        guard isRepeated || now >= nextChallenge else {
            return
        }

        if !isRepeated {
            nextChallenge = now.advanced(byNanoseconds: Self.challengeIntervalNanoseconds)
        }

        duty = .now
    }

    /// Has the acknowledgment of new data wait for more, or go when enough has come.
    private mutating func noteData(now: TransportInstant) {
        unacknowledgedSegmentCount += 1

        if unacknowledgedSegmentCount >= Self.segmentsPerAcknowledgment {
            duty = .now
        } else if duty == .none {
            duty = .later(now.advanced(byNanoseconds: limits.acknowledgmentDelayNanoseconds))
        }
    }

    // MARK: - Reading

    /// Moves the first bytes to the start of `output`, as many as fit. Returns how many.
    mutating func read(into output: inout MutableSpan<UInt8>) -> Int {
        let byteCount = min(queue.count, output.count)
        queue.copy(from: 0, count: byteCount, into: &output, at: 0)
        queue.removeFirst(byteCount)

        // A peer with little left to send into waits for this. One with more hears with the next
        // acknowledgment.
        let offeredWindow = offeredEnd.offset(from: next)

        if !isFinished, offeredEnd != windowEnd,
            window < limits.segmentByteCount || offeredWindow >= Self.worthwhileWindowFactor * window
        {
            duty = .now
        }

        return byteCount
    }

    /// Drops what has not been read.
    mutating func discard() {
        queue.removeAll()
    }

    // MARK: - Acknowledging

    /// Whether the peer has to hear from this side now, even if there is no data for it.
    func owesAcknowledgment(now: TransportInstant) -> Bool {
        switch duty {
        case .none: false
        case .later(let instant): instant <= now
        case .now: true
        }
    }

    /// The window to offer in the segment being sent, which also acknowledges all that has come.
    mutating func acknowledge() -> UInt16 {
        windowEnd = offeredEnd
        duty = .none
        unacknowledgedSegmentCount = 0

        return UInt16(window)
    }
}
