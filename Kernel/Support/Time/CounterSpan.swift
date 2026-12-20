/// How a span of time is counted on a counter of a given frequency, and how long a count is. A span
/// rounds up to counts and a count rounds down to time, so a wait is never shorter than what was
/// asked: the arithmetic of a task's sleep by the hardware counter, and of a clock over it.
///
/// Every result saturates at `UInt64.max` instead of trapping: a deadline that far away never comes,
/// which suits a sleep nobody expects to end except by cancellation.
public enum CounterSpan {
    /// Attoseconds in a nanosecond, `Duration`'s finest unit in its coarser one.
    private static let attosecondsPerNanosecond: Int64 = 1_000_000_000

    /// Nanoseconds in a second.
    private static let nanosecondsPerSecond: UInt64 = 1_000_000_000

    /// The counts that cover `seconds` plus `attoseconds`, as `Duration.components` gives them, on a
    /// counter that advances `countsPerSecond` times a second: rounded up, zero for a span that is
    /// not positive, `UInt64.max` when it does not fit.
    ///
    /// The part below a second is rounded up to whole nanoseconds, then to whole counts: each
    /// product fits in 64 bits for any 32-bit frequency, as `CNTFRQ_EL0`'s is, since there are at
    /// most 10^9 nanoseconds in it.
    public static func counts(seconds: Int64, attoseconds: Int64, countsPerSecond: UInt64) -> UInt64 {
        guard seconds >= 0, attoseconds >= 0, seconds > 0 || attoseconds > 0 else {
            return 0
        }

        let nanoseconds = UInt64((attoseconds + attosecondsPerNanosecond - 1) / attosecondsPerNanosecond)
        let (partProduct, partOverflowed) = nanoseconds.multipliedReportingOverflow(by: countsPerSecond)
        let partCounts = partProduct / nanosecondsPerSecond + (partProduct % nanosecondsPerSecond == 0 ? 0 : 1)
        let (wholeCounts, wholeOverflowed) = UInt64(seconds).multipliedReportingOverflow(by: countsPerSecond)
        let (total, totalOverflowed) = wholeCounts.addingReportingOverflow(partCounts)

        return partOverflowed || wholeOverflowed || totalOverflowed ? .max : total
    }

    /// The count `counts` after `start`, or `UInt64.max` when that does not fit.
    public static func deadline(from start: UInt64, adding counts: UInt64) -> UInt64 {
        let (deadline, overflowed) = start.addingReportingOverflow(counts)
        return overflowed ? .max : deadline
    }

    /// The nanoseconds that `counts` of a counter that advances `countsPerSecond` times a second have
    /// taken: rounded down, `UInt64.max` when they do not fit.
    ///
    /// Whole seconds and the counts left over are converted apart: the product of every count and
    /// 10^9 would overflow within minutes of the counter's start. The rest is less than a second's
    /// counts, so its product fits in 64 bits for any 32-bit frequency.
    ///
    /// - Precondition: `countsPerSecond` is at least 1, and fits in 32 bits.
    public static func nanoseconds(ofCounts counts: UInt64, countsPerSecond: UInt64) -> UInt64 {
        let (seconds, rest) = counts.quotientAndRemainder(dividingBy: countsPerSecond)
        let part = rest * nanosecondsPerSecond / countsPerSecond
        let (whole, wholeOverflowed) = seconds.multipliedReportingOverflow(by: nanosecondsPerSecond)
        let (total, totalOverflowed) = whole.addingReportingOverflow(part)

        return wholeOverflowed || totalOverflowed ? .max : total
    }
}
