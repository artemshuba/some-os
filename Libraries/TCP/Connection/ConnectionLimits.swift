/// How much a connection holds and how long it waits. Its memory is taken once, when it is made.
public struct ConnectionLimits: Equatable, Sendable {
    /// The longest an acknowledgment may wait (RFC 9293, MUST-40), in nanoseconds.
    private static let longestAcknowledgmentDelay: UInt64 = 500_000_000

    /// The most data in one segment, either way. The connection offers it to the peer. On Ethernet it
    /// is 1460: a packet of 1500 bytes without its two headers of 20.
    public let segmentByteCount: Int

    /// How many received bytes wait to be read.
    public let receiveCapacity: Int

    /// The most bytes the peer may send ahead of an acknowledgment, the largest window offered.
    public let windowByteCount: Int

    /// How many separate ranges of data past a gap are kept.
    public let rangeCount: Int

    /// How many written bytes wait until the peer has them.
    public let sendCapacity: Int

    /// How long the acknowledgment of a single segment waits for something to travel with.
    public let acknowledgmentDelayNanoseconds: UInt64

    /// How long a closed connection answers the segments still under way, twice the longest life of a
    /// segment, `2MSL` (RFC 9293, 3.4.2).
    public let timeWaitNanoseconds: UInt64

    /// How long the peer may have closed nothing and sent nothing once this side has closed.
    public let finishWaitNanoseconds: UInt64

    /// How long the peer may leave what it was sent unanswered (RFC 9293, 3.8.3, `R2`).
    public let answerTimeoutNanoseconds: UInt64

    /// How many times the answer to a SYN is sent again.
    public let synchronizeRetryCount: Int

    /// The most bytes of a segment with its header: what an output buffer holds.
    public var outputByteCount: Int {
        SegmentHeader.byteCount + max(segmentByteCount, SegmentOptions.maximumSegmentSizeByteCount)
    }

    /// These limits, or nil when one is zero or negative, when a segment does not fit a window or the
    /// window its field or the room behind it, or when acknowledgments would wait too long.
    ///
    /// The defaults give up on a SYN sooner than RFC 9293 asks (MUST-23): until the peer answers, anyone
    /// can have sent it, and it holds a place.
    public init?(
        segmentByteCount: Int = 1460, receiveCapacity: Int = 6144, windowByteCount: Int = 5840,
        rangeCount: Int = 4, sendCapacity: Int = 6144, acknowledgmentDelayNanoseconds: UInt64 = 200_000_000,
        timeWaitNanoseconds: UInt64 = 60_000_000_000, finishWaitNanoseconds: UInt64 = 60_000_000_000,
        answerTimeoutNanoseconds: UInt64 = 100_000_000_000, synchronizeRetryCount: Int = 5
    ) {
        guard segmentByteCount > 0, segmentByteCount <= windowByteCount, windowByteCount <= receiveCapacity,
            windowByteCount <= Int(UInt16.max), rangeCount >= 0, sendCapacity > 0, timeWaitNanoseconds > 0,
            finishWaitNanoseconds > 0, answerTimeoutNanoseconds > 0, synchronizeRetryCount >= 0,
            acknowledgmentDelayNanoseconds <= Self.longestAcknowledgmentDelay
        else {
            return nil
        }

        self.segmentByteCount = segmentByteCount
        self.receiveCapacity = receiveCapacity
        self.windowByteCount = windowByteCount
        self.rangeCount = rangeCount
        self.sendCapacity = sendCapacity
        self.acknowledgmentDelayNanoseconds = acknowledgmentDelayNanoseconds
        self.timeWaitNanoseconds = timeWaitNanoseconds
        self.finishWaitNanoseconds = finishWaitNanoseconds
        self.answerTimeoutNanoseconds = answerTimeoutNanoseconds
        self.synchronizeRetryCount = synchronizeRetryCount
    }
}
