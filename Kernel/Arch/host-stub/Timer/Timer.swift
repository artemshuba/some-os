import Support

/// The stub of `Timer` (`Kernel/Arch/aarch64/Timer/Timer.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public struct Timer: ~Copyable {
    public static let deviceTreeName: StaticString = "arm,armv8-timer"
    public static let deviceTreeInterruptIndex = 2

    public var countsPerSecond: UInt64 {
        notHosted()
    }

    public init(_ grant: consuming TimerGrant) {
        notHosted()
    }

    public mutating func start(ticksPerSecond: UInt64) throws(TimerError) {
        notHosted()
    }

    public borrowing func startOnThisCore() {
        notHosted()
    }

    public borrowing func acknowledgeTick() {
        notHosted()
    }
}
