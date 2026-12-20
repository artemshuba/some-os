/// A moment on a ``MonotonicClock``: nanoseconds since the clock's own start.
///
/// Moments of one clock compare; a moment says nothing about another clock, or about the date.
public struct ClockInstant: Comparable, Sendable, BitwiseCopyable {
    /// The time since the clock's start.
    public let nanoseconds: UInt64

    /// The moment `nanoseconds` after the clock's start.
    public init(nanoseconds: UInt64) {
        self.nanoseconds = nanoseconds
    }

    public static func < (left: ClockInstant, right: ClockInstant) -> Bool {
        left.nanoseconds < right.nanoseconds
    }

    /// The moment `nanoseconds` later, or the last one there is, which no clock reaches.
    public func advanced(byNanoseconds nanoseconds: UInt64) -> ClockInstant {
        let (sum, overflows) = self.nanoseconds.addingReportingOverflow(nanoseconds)
        return ClockInstant(nanoseconds: overflows ? .max : sum)
    }
}
