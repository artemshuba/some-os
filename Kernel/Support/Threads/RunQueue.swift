/// The scheduler's bookkeeping: which thread runs, which wait for their turn, and which have
/// finished and wait to be reclaimed.
///
/// It decides and does not switch: ``switchAway(leaving:)`` names the thread to run next, and its
/// caller switches to it. Turns go round in order: a thread that gives way joins the end of the
/// ready queue, and the thread at its front runs.
///
/// A finished thread cannot give back the stack it still runs on, so it waits in a list until
/// ``takeFinished()``. The running thread is never in that list: a thread enters it only as it
/// leaves the CPU.
///
/// - Context: Thread, one caller at a time. The queue allocates, as arrays do.
public struct RunQueue<Thread: Schedulable> {
    /// What becomes of the running thread as it leaves the CPU.
    public enum Departure {
        /// It gives way and waits for another turn.
        case staysReady

        /// It is done for good.
        case finishes
    }

    /// The thread on the CPU.
    public private(set) var running: Thread

    /// The threads waiting for a turn, first in line first.
    private var ready: [Thread] = []

    /// The threads that finished since the last ``takeFinished()``, none of them running.
    private var finished: [Thread] = []

    /// How many threads wait for a turn.
    public var readyCount: Int { ready.count }

    /// A queue whose only thread is `running`, the code on the CPU now.
    public init(running: Thread) {
        running.state = .running
        self.running = running
    }

    /// Puts `thread`, which the queue does not hold yet, at the end of the line.
    ///
    /// - Important: Traps unless the thread is new.
    public mutating func makeReady(_ thread: Thread) {
        precondition(thread.state == .new, "only a new thread can be made ready")
        thread.state = .ready
        ready.append(thread)
    }

    /// Takes the running thread off the CPU for `departure` and returns the thread to run instead,
    /// the first in line, now marked running. Returns nil when the running thread stays ready and
    /// nobody else is: it goes on running, and nothing changes.
    ///
    /// - Important: Traps when the running thread finishes and nobody is ready; the caller checks
    ///   ``readyCount`` first.
    public mutating func switchAway(leaving departure: Departure) -> Thread? {
        let leaving = running

        switch departure {
        case .staysReady:
            guard !ready.isEmpty else {
                return nil
            }

            leaving.state = .ready
            ready.append(leaving)
        case .finishes:
            precondition(!ready.isEmpty, "a finishing thread needs another to run")
            leaving.state = .finished
            finished.append(leaving)
        }

        let next = ready.removeFirst()
        next.state = .running
        running = next
        return next
    }

    /// The threads that finished since the last call, oldest first, which the queue now lets go.
    public mutating func takeFinished() -> [Thread] {
        let taken = finished
        finished = []
        return taken
    }
}
