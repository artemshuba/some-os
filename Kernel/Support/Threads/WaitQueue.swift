/// The threads waiting for a signal, and whether a signal came that no thread was waiting for.
///
/// The bookkeeping of the kernel's `Event`, without the blocking: its caller blocks the threads
/// this queue says must wait, and makes ready the ones it hands back. A signal with nobody waiting
/// is remembered, once: the next wait takes it and does not block, and further signals before that
/// wait change nothing.
///
/// - Context: Thread, one caller at a time. The queue allocates, as arrays do.
public struct WaitQueue<Thread: AnyObject> {
    /// The waiting threads, first to wait first.
    private var waiters: [Thread] = []

    /// Whether a signal came while nobody waited, not yet taken by a wait.
    public private(set) var hasPendingSignal = false

    /// How many threads wait.
    public var waiterCount: Int { waiters.count }

    /// An empty queue with no signal pending.
    public init() {}

    /// What `thread`, about to wait, must do: takes the pending signal and returns false, so the
    /// thread goes on; or, with no signal pending, queues it and returns true, so it blocks.
    public mutating func mustBlock(_ thread: Thread) -> Bool {
        if hasPendingSignal {
            hasPendingSignal = false
            return false
        }

        waiters.append(thread)
        return true
    }

    /// Signals once: returns the thread that waited longest, now out of the queue, for the caller
    /// to make ready; or, with nobody waiting, remembers the signal and returns nil.
    public mutating func signal() -> Thread? {
        guard !waiters.isEmpty else {
            hasPendingSignal = true
            return nil
        }

        return waiters.removeFirst()
    }
}
