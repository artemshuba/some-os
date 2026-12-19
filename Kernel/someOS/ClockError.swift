/// Why a sleep on a clock ended before its deadline.
public enum ClockError: Error, Equatable, Sendable {
    /// The domain does not hold the clock.
    case closed

    /// The sleeping task was cancelled.
    case cancelled
}
