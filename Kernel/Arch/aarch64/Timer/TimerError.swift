/// Why the timer cannot tick as asked.
///
/// Thrown by ``Timer/start(ticksPerSecond:)``. Nothing was started: the timer stays stopped. The
/// kernel cannot run without its tick, so the caller panics with ``reason``.
public enum TimerError: Error, Equatable {
    /// The rate asked for is zero, or faster than the counter advances, which includes a counter
    /// whose frequency reads zero because the firmware never programmed it.
    case unsupportedRate(ticksPerSecond: UInt64, countsPerSecond: UInt64)

    /// The violated expectation, in words for a panic message.
    public var reason: StaticString {
        switch self {
        case .unsupportedRate:
            "the timer cannot tick at the rate asked for"
        }
    }
}
