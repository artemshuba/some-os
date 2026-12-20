import someOS

/// What sleeper is started with: its console, a clock lent to every life, the clocks the kernel gives
/// it for good, and what each life is to do.
public struct SleeperGrant: ~Copyable, Sendable {
    /// Sleeper's own console.
    public let console: Console

    /// The clock its first task waits on.
    public let clock: MonotonicClock

    /// Rights to the same clock, one for each life that finishes: sleeper owns what it receives, so
    /// tasks beside its first can wait on it.
    public let ownClocks: Receiver<MonotonicClock>

    /// Whether the next life is to fault while its first task waits for a deadline, one for each life.
    public let faults: Receiver<Bool>

    public init(
        console: consuming Console,
        clock: consuming MonotonicClock,
        ownClocks: consuming Receiver<MonotonicClock>,
        faults: consuming Receiver<Bool>
    ) {
        self.console = console
        self.clock = clock
        self.ownClocks = ownClocks
        self.faults = faults
    }
}
