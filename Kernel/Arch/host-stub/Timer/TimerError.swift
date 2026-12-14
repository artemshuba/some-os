/// The stub of `TimerError` (`Kernel/Arch/aarch64/Timer/TimerError.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public enum TimerError: Error, Equatable {
    case unsupportedRate(ticksPerSecond: UInt64, countsPerSecond: UInt64)

    public var reason: StaticString {
        notHosted()
    }
}
