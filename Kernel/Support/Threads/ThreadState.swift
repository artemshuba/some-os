/// Where a thread is in its life, as the scheduler sees it.
public enum ThreadState: Equatable, Sendable {
    /// Made, and not yet handed to the scheduler.
    case new

    /// Waiting for its turn: in the ready queue, or, for the idle thread, off the CPU.
    case ready

    /// On the CPU now.
    case running

    /// Asleep until a tick of the timer comes.
    case sleeping

    /// Blocked until another thread makes it ready: on an event, or until a thread it joins
    /// finishes.
    case waiting

    /// Done for good. Its stack is given back once another thread runs.
    case finished
}
