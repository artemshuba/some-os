/// One side's bytes on their way to the peer: what it has acknowledged, what it has been sent and
/// what it takes (RFC 9293, 3.3.1, "Send Sequence Variables").
///
/// A byte stays in the queue until the peer acknowledges it, since until then it may have to be sent
/// again. That the link has carried it proves nothing.
struct SendStream {
    /// What the next segment carries.
    struct Portion: Equatable {
        /// Where its data starts, in bytes from the first unacknowledged one.
        let offset: Int

        /// How many bytes of data it has.
        let byteCount: Int

        /// Whether it ends the stream.
        let finishes: Bool

        /// Whether nothing written is left to send after it.
        let isLast: Bool
    }

    /// What to do about an answer that has not come.
    enum Expiry: Equatable {
        /// Nothing: there is still time.
        case none

        /// To send again. After the SYN this is the connection's to do.
        case retry

        /// To give the connection up.
        case giveUp
    }

    /// How far the end of the stream has got.
    private enum Finish {
        /// More may be written.
        case open

        /// Nothing more is written.
        case requested

        /// The peer has the whole stream.
        case acknowledged
    }

    /// A segment at ``unacknowledged`` that goes whatever is under way.
    private enum Demand {
        /// What was sent there once, because it seems lost.
        case repetition

        /// As much as the window takes, and one byte or the FIN even if it takes nothing.
        case probe
    }

    /// The data a segment may carry when the peer names no size (RFC 9293, MUST-15).
    private static let defaultSegmentByteCount = 536

    /// The least data a segment is cut to, whatever the peer says: what is left of the 68 bytes every
    /// link carries (RFC 791, 3.2) after two headers of 20.
    private static let leastSegmentByteCount = 28

    /// What part of the largest window is worth a segment shorter than a full one: a half
    /// (RFC 9293, 3.8.6.2.1, `Fs`).
    private static let worthwhileWindowDivisor = 2

    /// The bytes from ``unacknowledged`` on.
    private(set) var queue: ByteQueue

    /// The most data in one segment to this peer.
    private let segmentByteCount: Int

    private let limits: ConnectionLimits

    /// The first number the peer has not acknowledged, `SND.UNA`.
    private(set) var unacknowledged: SequenceNumber

    /// The next number to send. It goes back to ``unacknowledged`` when all after that seems lost.
    private var next: SequenceNumber

    /// The first number never sent, `SND.NXT`.
    private(set) var end: SequenceNumber

    private var window: PeerWindow
    private var congestion: CongestionWindow
    private var timer = RetransmissionTimer()
    private var finish = Finish.open
    private var demand: Demand?

    /// Whether the peer has acknowledged the SYN.
    private var isOpen = false

    /// When something was last sent.
    private var lastSend: TransportInstant?

    /// How many more bytes may be written.
    var freeCount: Int { queue.freeCount }

    /// Whether this side has closed the stream.
    var isFinishRequested: Bool { finish != .open }

    /// Whether the peer has acknowledged the whole stream, its FIN included.
    var isFinishAcknowledged: Bool { finish == .acknowledged }

    /// When ``expire(now:)`` has something to do, or nil while nothing waits for an answer.
    var deadline: TransportInstant? { timer.deadline }

    /// How many numbers are under way, as far as this side knows, `FlightSize`.
    private var flight: Int { next.offset(from: unacknowledged) }

    /// The stream that answers the SYN `header`, its own SYN at `initial` and not sent yet. It keeps
    /// its bytes in `queue`.
    init(initial: SequenceNumber, answering header: SegmentHeader, limits: ConnectionLimits, queue: ByteQueue) {
        // A peer that names zero names nothing.
        let offered = header.maximumSegmentSize.map { Int($0) } ?? 0
        let usable = offered == 0 ? Self.defaultSegmentByteCount : max(offered, Self.leastSegmentByteCount)

        self.queue = queue
        self.limits = limits
        segmentByteCount = min(usable, limits.segmentByteCount)
        unacknowledged = initial
        next = initial
        end = initial
        window = PeerWindow(of: header, initial: initial)
        congestion = CongestionWindow(segmentByteCount: segmentByteCount, initial: initial)
    }

    // MARK: - Writing

    /// Takes the first of `bytes`, as many as there is room for. Returns how many.
    mutating func append(_ bytes: Span<UInt8>) -> Int {
        queue.append(bytes)
    }

    /// Ends the stream after what has been written.
    mutating func requestFinish() {
        if finish == .open {
            finish = .requested
        }
    }

    // MARK: - Acknowledgments

    /// Whether a peer of this connection can have sent `acknowledgment`: it names nothing that was not
    /// sent, and is no older than a whole window (RFC 5961, 5.2).
    func isPlausible(_ acknowledgment: SequenceNumber) -> Bool {
        acknowledgment.offset(from: end) <= 0
            && acknowledgment.offset(from: unacknowledged) >= -window.largestByteCount
    }

    /// Whether `acknowledgment` is for something sent and not acknowledged before.
    func isNew(_ acknowledgment: SequenceNumber) -> Bool {
        acknowledgment.offset(from: unacknowledged) > 0 && acknowledgment.offset(from: end) <= 0
    }

    /// Takes the peer's word that it has everything before `acknowledgment`, and how much more it takes.
    ///
    /// - Precondition: ``isPlausible(_:)`` says yes.
    mutating func acknowledge(_ acknowledgment: SequenceNumber, under header: SegmentHeader, now: TransportInstant) {
        // RFC 5681, section 2. At a closed window, the answers to probes look the same.
        let isDuplicate =
            acknowledgment == unacknowledged && unacknowledged != end && header.sequenceCount == 0
            && window.byteCount > 0 && Int(header.window) == window.byteCount

        if isNew(acknowledgment) {
            if isOpen {
                advance(to: acknowledgment, now: now)
            } else {
                open(with: acknowledgment, now: now)
            }
        }

        guard acknowledgment == unacknowledged else {
            return
        }

        window.update(header, acknowledgment: acknowledgment)

        guard window.byteCount > 0 else {
            // Only a probe goes there.
            demand = nil
            timer.noteAnswer(now: now)
            return
        }

        if isDuplicate, congestion.noteDuplicate(of: acknowledgment, flight: flight, end: end) {
            demand = .repetition
            timer.stop()
        }
    }

    /// Begins the stream after the SYN, which `acknowledgment` answers.
    private mutating func open(with acknowledgment: SequenceNumber, now: TransportInstant) {
        isOpen = true
        unacknowledged = acknowledgment
        timer.finishMeasurement(with: acknowledgment, now: now)

        if timer.expiryCount > 0 {
            timer.restartAfterLostSynchronize()
            congestion.beginAfterLostSynchronize()
        }

        timer.noteProgress()
    }

    /// Drops what `acknowledgment` covers, and goes on with what is left.
    private mutating func advance(to acknowledgment: SequenceNumber, now: TransportInstant) {
        let count = acknowledgment.offset(from: unacknowledged)

        // The FIN takes a number, but no byte of the queue.
        if count > queue.count {
            finish = .acknowledged
        }

        queue.removeFirst(min(acknowledgment.offset(from: unacknowledged), queue.count))
        unacknowledged = acknowledgment
        demand = nil

        if next.offset(from: acknowledgment) < 0 {
            next = acknowledgment
        }

        timer.finishMeasurement(with: acknowledgment, now: now)
        let response = congestion.acknowledge(acknowledgment, count: count, flight: flight)
        timer.noteProgress(keepsRunning: response == .repeatSegment(isFirst: false))

        if case .repeatSegment = response {
            demand = .repetition
        }

        if unacknowledged != end {
            timer.noteSilence(now: now)
            timer.start(isProbing: false, now: now)
        }
    }

    // MARK: - Sending

    /// Counts the SYN as sent.
    mutating func didSendSynchronize(now: TransportInstant) {
        let isRepeated = end != unacknowledged
        next = unacknowledged.advanced(by: 1)
        end = next

        if isRepeated {
            timer.cancelMeasurement()
        } else {
            timer.beginMeasurement(until: end, now: now)
        }

        timer.start(isProbing: false, now: now)
    }

    /// Looks whether the peer has owed an answer for too long, and has the next portion be what it did
    /// not answer.
    mutating func expire(now: TransportInstant) -> Expiry {
        guard timer.hasExpired(now: now) else {
            return .none
        }

        guard isOpen else {
            guard timer.expiryCount < limits.synchronizeRetryCount else {
                return .giveUp
            }

            timer.backOff()
            return .retry
        }

        guard timer.silence(now: now) < limits.answerTimeoutNanoseconds else {
            return .giveUp
        }

        if window.byteCount == 0 || flight == 0 {
            timer.backOffProbe()
            demand = .probe
        } else {
            timer.backOff()
            congestion.timeOut(flight: flight, end: end)
            demand = .repetition
        }

        next = unacknowledged

        return .retry
    }

    /// What to send now, or nil when it is better to wait, or there is nothing.
    ///
    /// A short segment waits for more data or for a larger window, lest the stream fall apart into
    /// small ones (RFC 9293, 3.8.6.2.1). With `delaysSmallSegments` it also waits until everything sent
    /// is acknowledged (RFC 9293, 3.7.4), unless it ends the stream.
    mutating func nextPortion(delaysSmallSegments: Bool, now: TransportInstant) -> Portion? {
        guard isOpen, finish != .acknowledged else {
            return nil
        }

        if let demand {
            return portion(for: demand)
        }

        if unacknowledged == end, let lastSend, lastSend.advanced(byNanoseconds: timer.timeout) <= now {
            congestion.restartAfterPause()
        }

        if let portion = usualPortion(delaysSmallSegments: delaysSmallSegments) {
            return portion
        }

        // Whatever the peer does not have yet needs a deadline, or the stream could stop for good. With
        // nothing under way only the peer's window holds the rest back. Word of a larger one may be lost,
        // so the peer is asked (RFC 9293, 3.8.6.1).
        if queue.count > 0 || finish == .requested {
            timer.start(isProbing: flight == 0, now: now)
        }

        return nil
    }

    /// The portion at ``next``, as far as both windows allow it.
    private func usualPortion(delaysSmallSegments: Bool) -> Portion? {
        let sent = flight

        // The FIN has gone, and nothing follows it.
        guard sent <= queue.count else {
            return nil
        }

        let unsent = queue.count - sent
        // A peer that took its window back leaves less than nothing.
        let usable = max(min(window.byteCount, congestion.allowedByteCount) - sent, 0)
        let byteCount = min(unsent, usable, segmentByteCount)
        let isLast = byteCount == unsent
        let finishes = isLast && finish == .requested && usable > unsent

        guard byteCount > 0 || finishes else {
            return nil
        }

        let isFull = byteCount == segmentByteCount
        let mayBeShort = sent == 0 || !delaysSmallSegments || finish == .requested
        let isWorthwhile = isLast || byteCount >= window.largestByteCount / Self.worthwhileWindowDivisor

        guard isFull || finishes || mayBeShort && isWorthwhile else {
            return nil
        }

        return Portion(offset: sent, byteCount: byteCount, finishes: finishes, isLast: isLast)
    }

    /// The portion at ``unacknowledged`` that `demand` asks for.
    private func portion(for demand: Demand) -> Portion {
        // How many numbers it may take: those sent before, or all there are.
        let reach = demand == .repetition ? end.offset(from: unacknowledged) : queue.count + 1
        let byteCount = min(queue.count, segmentByteCount, reach, max(window.byteCount, 1))
        let isLast = byteCount == queue.count
        let finishes =
            isLast && finish == .requested && reach > byteCount && (byteCount == 0 || window.byteCount > byteCount)

        return Portion(offset: 0, byteCount: byteCount, finishes: finishes, isLast: isLast)
    }

    /// Copies the data of `portion` to `offset` in `output`, and counts the portion as sent.
    ///
    /// - Precondition: the portion is what ``nextPortion(delaysSmallSegments:now:)`` gave, and fits.
    mutating func send(
        _ portion: Portion, into output: inout MutableSpan<UInt8>, at offset: Int, now: TransportInstant
    ) {
        let start = number(of: portion)
        let portionEnd = start.advanced(by: portion.byteCount + (portion.finishes ? 1 : 0))
        queue.copy(from: portion.offset, count: portion.byteCount, into: &output, at: offset)

        // What was sent before cannot be timed (RFC 6298, section 3).
        if start == end {
            timer.beginMeasurement(until: portionEnd, now: now)
        } else {
            timer.cancelMeasurement()
        }

        // A closed window refuses the probe, so its byte goes again when the window opens.
        if window.byteCount > 0, portionEnd.offset(from: next) > 0 {
            next = portionEnd
        }

        if portionEnd.offset(from: end) > 0 {
            end = portionEnd
        }

        timer.start(isProbing: window.byteCount == 0, now: now)
        demand = nil
        lastSend = now
    }

    /// The number of the portion's first byte, or of its FIN.
    func number(of portion: Portion) -> SequenceNumber {
        unacknowledged.advanced(by: portion.offset)
    }
}
