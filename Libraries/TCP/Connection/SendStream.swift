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

    /// How far the end of the stream has got.
    private enum Finish {
        /// More may be written.
        case open

        /// Nothing more is written, and the FIN has not been sent.
        case requested

        /// The FIN has been sent.
        case sent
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
    private var queue: ByteQueue

    /// The most data in one segment to this peer.
    private let segmentByteCount: Int

    /// The first number the peer has not acknowledged, `SND.UNA`.
    private(set) var unacknowledged: SequenceNumber

    /// The next number to send, `SND.NXT`.
    private(set) var next: SequenceNumber

    /// How many bytes the peer takes from ``unacknowledged`` on, `SND.WND`.
    private var window: Int

    /// The largest window the peer has offered.
    private var largestWindow: Int

    /// The numbers of the segment that set ``window``, `SND.WL1` and `SND.WL2`. An older one does not
    /// change it.
    private var windowSequence: SequenceNumber
    private var windowAcknowledgment: SequenceNumber

    private var finish = Finish.open

    /// How many more bytes may be written.
    var freeCount: Int { queue.freeCount }

    /// Whether this side has closed the stream.
    var isFinishRequested: Bool { finish != .open }

    /// Whether the peer has acknowledged the whole stream, its FIN included.
    var isFinishAcknowledged: Bool { finish == .sent && unacknowledged == next }

    /// How many written bytes have been sent and not acknowledged.
    private var sentByteCount: Int {
        next.offset(from: unacknowledged) - (finish == .sent ? 1 : 0)
    }

    /// The stream that answers the SYN `header`, its own SYN at `initial` and not sent yet.
    init(initial: SequenceNumber, answering header: SegmentHeader, limits: ConnectionLimits) {
        // A peer that names zero names nothing.
        let offered = header.maximumSegmentSize.map { Int($0) } ?? 0
        let usable = offered == 0 ? Self.defaultSegmentByteCount : max(offered, Self.leastSegmentByteCount)

        queue = ByteQueue(capacity: limits.sendCapacity)
        segmentByteCount = min(usable, limits.segmentByteCount)
        unacknowledged = initial
        next = initial
        window = Int(header.window)
        largestWindow = window
        windowSequence = header.sequence
        windowAcknowledgment = initial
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
        acknowledgment.offset(from: next) <= 0 && acknowledgment.offset(from: unacknowledged) >= -largestWindow
    }

    /// Whether `acknowledgment` is for something sent and not acknowledged before.
    func isNew(_ acknowledgment: SequenceNumber) -> Bool {
        acknowledgment.offset(from: unacknowledged) > 0 && acknowledgment.offset(from: next) <= 0
    }

    /// Takes the peer's word that it has everything before `acknowledgment`, and how much more it takes.
    ///
    /// - Precondition: ``isPlausible(_:)`` says yes.
    mutating func acknowledge(_ acknowledgment: SequenceNumber, under header: SegmentHeader) {
        if isNew(acknowledgment) {
            // The SYN and the FIN take a number each, but no byte of the queue.
            queue.removeFirst(min(acknowledgment.offset(from: unacknowledged), queue.count))
            unacknowledged = acknowledgment
        }

        guard acknowledgment == unacknowledged else {
            return
        }

        let sequenceOffset = header.sequence.offset(from: windowSequence)

        if sequenceOffset > 0 || sequenceOffset == 0 && acknowledgment.offset(from: windowAcknowledgment) >= 0 {
            window = Int(header.window)
            largestWindow = max(largestWindow, window)
            windowSequence = header.sequence
            windowAcknowledgment = acknowledgment
        }
    }

    // MARK: - Sending

    /// Counts the SYN as sent.
    mutating func didSendSynchronize() {
        next = unacknowledged.advanced(by: 1)
    }

    /// What to send now, or nil when it is better to wait, or there is nothing.
    ///
    /// A short segment waits for more data or for a larger window, lest the stream fall apart into
    /// small ones (RFC 9293, 3.8.6.2.1). With `delaysSmallSegments` it also waits until everything sent
    /// is acknowledged (RFC 9293, 3.7.4), unless it ends the stream.
    func nextPortion(delaysSmallSegments: Bool) -> Portion? {
        guard finish != .sent else {
            return nil
        }

        let sent = sentByteCount
        let unsent = queue.count - sent
        // A peer that took its window back leaves less than nothing.
        let usable = max(window - sent, 0)
        let byteCount = min(unsent, usable, segmentByteCount)
        let isLast = byteCount == unsent
        let finishes = isLast && finish == .requested && usable > unsent

        guard byteCount > 0 || finishes else {
            return nil
        }

        let isFull = byteCount == segmentByteCount
        let mayBeShort = sent == 0 || !delaysSmallSegments || finish == .requested
        let isWorthwhile = isLast || byteCount >= largestWindow / Self.worthwhileWindowDivisor

        guard isFull || finishes || mayBeShort && isWorthwhile else {
            return nil
        }

        return Portion(offset: sent, byteCount: byteCount, finishes: finishes, isLast: isLast)
    }

    /// Copies the data of `portion` to `offset` in `output`, and counts the portion as sent.
    ///
    /// - Precondition: the portion is what ``nextPortion(delaysSmallSegments:)`` gave, and fits.
    mutating func send(_ portion: Portion, into output: inout MutableSpan<UInt8>, at offset: Int) {
        queue.copy(from: portion.offset, count: portion.byteCount, into: &output, at: offset)
        next = next.advanced(by: portion.byteCount + (portion.finishes ? 1 : 0))

        if portion.finishes {
            finish = .sent
        }
    }
}
