/// A moment on a clock that never goes back, in nanoseconds since the clock's own start.
///
/// The library reads no clock: whoever calls it says what time it is.
public struct TransportInstant: Comparable, Sendable, BitwiseCopyable {
    /// The time since the clock's start.
    public let nanoseconds: UInt64

    /// The moment this long after the clock's start.
    public init(nanoseconds: UInt64) {
        self.nanoseconds = nanoseconds
    }

    public static func < (left: TransportInstant, right: TransportInstant) -> Bool {
        left.nanoseconds < right.nanoseconds
    }

    /// The earlier of two moments, either of which may never come.
    static func earlier(_ first: TransportInstant?, _ second: TransportInstant?) -> TransportInstant? {
        guard let first, let second else {
            return first ?? second
        }

        return min(first, second)
    }

    /// The moment `nanoseconds` later, or the last one there is.
    func advanced(byNanoseconds nanoseconds: UInt64) -> TransportInstant {
        let (sum, overflows) = self.nanoseconds.addingReportingOverflow(nanoseconds)
        return TransportInstant(nanoseconds: overflows ? .max : sum)
    }
}
