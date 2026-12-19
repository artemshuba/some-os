/// How much may be under way without flooding the network between the two sides (RFC 5681), and what
/// duplicate acknowledgments say about losses (RFC 6582, "NewReno").
struct CongestionWindow {
    /// What an acknowledgment of new data asks for.
    enum Response: Equatable {
        /// Nothing.
        case proceed

        /// To send the first unacknowledged segment again: it was lost as well. `isFirst` says whether
        /// this is the first such answer since the loss.
        case repeatSegment(isFirst: Bool)
    }

    /// How many duplicates of an acknowledgment mean a loss (RFC 5681, 3.2).
    private static let duplicatesOfLoss = 3

    /// How many segments duplicates allow beyond the window before they mean a loss
    /// (RFC 5681, 3.2, step 1).
    private static let limitedTransmitCount = 2

    /// The fewest segments the threshold falls to (RFC 5681, equation 4).
    private static let leastThresholdCount = 2

    /// The segment sizes from which a connection begins with fewer segments (RFC 5681, 3.1).
    private static let largeSegmentByteCount = 2190
    private static let mediumSegmentByteCount = 1095

    /// The most the window grows to: what a peer can offer without window scaling.
    private static let greatestByteCount = 65_535

    private let segmentByteCount: Int

    /// The window, `cwnd`.
    private var byteCount: Int

    /// Up to which window it grows fast, `ssthresh`.
    private var threshold = CongestionWindow.greatestByteCount

    /// How many bytes have been acknowledged towards the next step of slow growth.
    private var creditByteCount = 0

    /// How many duplicates of the last acknowledgment have come.
    private var duplicateCount = 0

    /// How much was under way when the first of them came.
    private var flightBeforeDuplicates = 0

    /// The first number not sent at the last loss. Once passed, this boundary follows
    /// the acknowledgment so the two remain comparable on arbitrarily long streams.
    private var recoveryEnd: SequenceNumber

    /// Whether a lost segment is being replaced, up to ``recoveryEnd``.
    private var isRecovering = false

    /// Whether an acknowledgment has shown that more than one segment was lost.
    private var hasSeenPartialAnswer = false

    /// Whether the timer has run out since something new was acknowledged.
    private var hasTimedOut = false

    /// How many bytes may be under way now.
    var allowedByteCount: Int {
        let limitedCount = isRecovering ? 0 : min(duplicateCount, Self.limitedTransmitCount)
        return byteCount + limitedCount * segmentByteCount
    }

    /// The window of a connection whose first number is `initial`.
    init(segmentByteCount: Int, initial: SequenceNumber) {
        self.segmentByteCount = segmentByteCount
        byteCount = Self.initialByteCount(of: segmentByteCount)
        recoveryEnd = initial
    }

    /// The window a connection begins with, and begins with again after a pause.
    private static func initialByteCount(of segmentByteCount: Int) -> Int {
        switch segmentByteCount {
        case ...mediumSegmentByteCount: 4 * segmentByteCount
        case ...largeSegmentByteCount: 3 * segmentByteCount
        default: 2 * segmentByteCount
        }
    }

    // MARK: - Acknowledgments

    /// Grows the window, or goes on with a recovery, after `acknowledgment` of `count` new numbers.
    /// `flight` is what is still under way.
    mutating func acknowledge(_ acknowledgment: SequenceNumber, count: Int, flight: Int) -> Response {
        duplicateCount = 0
        hasTimedOut = false

        guard isRecovering else {
            // RFC 6582, section 6. Keep the strict comparison for a timeout's last byte.
            if acknowledgment.offset(from: recoveryEnd) > 0 {
                recoveryEnd = acknowledgment.advanced(by: -1)
            }

            grow(by: count)
            return .proceed
        }

        guard acknowledgment.offset(from: recoveryEnd) < 0 else {
            // With little under way, a whole window at once would be a burst.
            isRecovering = false
            byteCount = min(threshold, max(flight, segmentByteCount) + segmentByteCount)
            return .proceed
        }

        // What was acknowledged has left the network, and so has the segment that brought this answer.
        byteCount = max(byteCount - count, 0) + (count >= segmentByteCount ? segmentByteCount : 0)
        byteCount = max(byteCount, segmentByteCount)
        let isFirst = !hasSeenPartialAnswer
        hasSeenPartialAnswer = true

        return .repeatSegment(isFirst: isFirst)
    }

    /// Counts a duplicate of `acknowledgment`. Returns whether it means that the segment there was lost.
    ///
    /// `flight` is what is under way, and `end` the first number not sent.
    mutating func noteDuplicate(of acknowledgment: SequenceNumber, flight: Int, end: SequenceNumber) -> Bool {
        if isRecovering {
            // Another segment has left the network.
            byteCount = min(byteCount + segmentByteCount, Self.greatestByteCount)
            return false
        }

        if duplicateCount == 0 {
            flightBeforeDuplicates = flight
        }

        duplicateCount += 1

        guard duplicateCount == Self.duplicatesOfLoss, acknowledgment.offset(from: recoveryEnd) > 0 else {
            return false
        }

        lowerThreshold(flight: flightBeforeDuplicates)
        byteCount = threshold + Self.duplicatesOfLoss * segmentByteCount
        recoveryEnd = end
        isRecovering = true
        hasSeenPartialAnswer = false

        return true
    }

    // MARK: - Pauses

    /// Falls back to one segment after the timer ran out. `flight` is what was under way, and `end` the
    /// first number not sent.
    mutating func timeOut(flight: Int, end: SequenceNumber) {
        // A segment lost twice says no more about the network than one lost once.
        if !hasTimedOut {
            lowerThreshold(flight: flight)
        }

        byteCount = segmentByteCount
        creditByteCount = 0
        duplicateCount = 0
        recoveryEnd = end
        isRecovering = false
        hasTimedOut = true
    }

    /// Begins with one segment, because the SYN had to be sent again (RFC 5681, 3.1).
    mutating func beginAfterLostSynchronize() {
        byteCount = segmentByteCount
    }

    /// Begins anew after a pause in which the network may have changed (RFC 5681, 4.1).
    mutating func restartAfterPause() {
        byteCount = min(byteCount, Self.initialByteCount(of: segmentByteCount))
    }

    /// Sets the threshold to half of what was under way.
    private mutating func lowerThreshold(flight: Int) {
        threshold = max(flight / 2, Self.leastThresholdCount * segmentByteCount)
        creditByteCount = 0
    }

    /// Grows by what was acknowledged below the threshold, and by one segment a round trip above it.
    private mutating func grow(by count: Int) {
        if byteCount < threshold {
            byteCount += min(count, segmentByteCount)
        } else {
            creditByteCount += count

            if creditByteCount >= byteCount {
                creditByteCount -= byteCount
                byteCount += segmentByteCount
            }
        }

        byteCount = min(byteCount, Self.greatestByteCount)
    }
}
