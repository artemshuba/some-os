/// Where a thread is in its life, as the scheduler sees it.
public enum ThreadState: Equatable, Sendable {
    /// Made, and not yet handed to the scheduler.
    case new

    /// Waiting in the ready queue for its turn.
    case ready

    /// On the CPU now.
    case running

    /// Done for good. Its stack is given back once another thread runs.
    case finished
}
