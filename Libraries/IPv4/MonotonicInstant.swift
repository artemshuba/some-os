/// A moment on a clock that never goes back, in nanoseconds since the clock's own start.
///
/// The library reads no clock: whoever calls it says what time it is.
public struct MonotonicInstant: Comparable, Sendable, BitwiseCopyable {
    /// The time since the clock's start.
    public let nanoseconds: UInt64

    /// The moment this long after the clock's start.
    public init(nanoseconds: UInt64) {
        self.nanoseconds = nanoseconds
    }

    public static func < (left: MonotonicInstant, right: MonotonicInstant) -> Bool {
        left.nanoseconds < right.nanoseconds
    }

    /// The moment `nanoseconds` later, or the last one there is.
    func advanced(byNanoseconds nanoseconds: UInt64) -> MonotonicInstant {
        let (sum, overflows) = self.nanoseconds.addingReportingOverflow(nanoseconds)
        return MonotonicInstant(nanoseconds: overflows ? .max : sum)
    }
}
