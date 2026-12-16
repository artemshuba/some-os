import Support

/// Something one thread waits for and another says has happened.
///
/// ``wait()`` blocks until ``signal()``; a signal with nobody waiting is kept for the next wait,
/// once. Each signal wakes one waiter, the one that waited longest. The bookkeeping is
/// ``WaitQueue``'s; this type blocks and wakes through the scheduler.
///
/// A caller that changes a condition all waiters must check again uses `wakeAll()`. The condition
/// is checked under the kernel lock before waiting, so no signal needs to be saved for later.
///
/// A class: the threads that share an event share one object.
///
/// - Context: Thread; all operations panic in any other. A handler never signals: it publishes
///   through atomics, and a thread reads them.
final class Event {
    /// The waiting threads, and a signal nobody was waiting for.
    private var waiters = WaitQueue<KernelThread>()

    /// Blocks the running thread until ``signal()`` is called; returns at once, taking the signal,
    /// if one came since the last wait.
    ///
    /// Panics in a task's code, which must not block its thread.
    func wait() {
        // The running thread is read first, which checks for thread context.
        let waiter = Scheduler.current
        Scheduler.requireMaySwitch()

        if waiters.mustBlock(waiter) {
            Scheduler.block()
        }
    }

    /// Wakes the thread that waited longest, or keeps the signal for the next wait.
    func signal() {
        Scheduler.requireThreadContext()

        if let waiter = waiters.signal() {
            Scheduler.makeReady(waiter)
        }
    }

    /// Wakes every current waiter, without leaving a signal for the next one.
    func wakeAll() {
        Scheduler.requireThreadContext()

        while waiters.waiterCount > 0 {
            signal()
        }
    }
}
