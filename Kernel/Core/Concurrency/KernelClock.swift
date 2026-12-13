import Support
import _Concurrency

/// How a task sleeps: by ticks of the kernel's timer, the only clock the kernel keeps.
///
/// A sleeping task's continuation is filed under the tick it is due. The interrupt handler only
/// counts ticks; in thread context, before every switch, the scheduler calls
/// ``wakeDue(atTick:)``, which takes the due continuations off the list and only then resumes each,
/// which enqueues the task's next job. A task therefore wakes at the scheduler's first turn after
/// its tick, as a thread does.
///
/// Swift's own `Task.sleep` and `ContinuousClock` are unavailable in Embedded Swift 6.4.3;
/// `Task.sleep(for:)` in `Task+KernelClock.swift` gives kernel code the standard spelling over this.
///
/// - Context: Thread; every operation panics in any other.
enum KernelClock {
    /// What a sleep's cancellation handler needs from its operation: the entry it filed. A class,
    /// so both closures share it.
    ///
    /// Unchecked: one CPU and a kernel that is not preemptible, so the operation and the handler
    /// never run at the same time; both run in thread context.
    private final class Ticket: @unchecked Sendable {
        /// The filed entry; nil until the operation filed it.
        var id: TaskSleepers<UnsafeContinuation<Bool, Never>>.ID?
    }

    /// The sleeping tasks' continuations, resumed with whether the sleep was cancelled.
    ///
    /// Exempt by hand: thread context only, and never across a switch, as `queue` in `Scheduler`.
    nonisolated(unsafe) private static var sleepers = unsafe TaskSleepers<UnsafeContinuation<Bool, Never>>()

    /// How long one tick lasts, in attoseconds: `Duration`'s finest unit.
    private static let attosecondsPerTick = Int64(1_000_000_000_000_000_000 / BootTicks.ticksPerSecond)

    /// Suspends the calling task for `ticks` ticks of the timer at least, or until it is cancelled.
    /// Zero ticks still suspends, until the next turn of the scheduler.
    ///
    /// - Throws: `CancellationError` when the task is cancelled before or during the sleep.
    static func sleep(ticks: UInt64) async throws(CancellationError) {
        guard !Task.isCancelled else {
            throw CancellationError()
        }

        let dueTick = InterruptPath.tickCount + ticks
        let ticket = Ticket()

        let cancelled = await withTaskCancellationHandler {
            await unsafe withUnsafeContinuation { (continuation: UnsafeContinuation<Bool, Never>) in
                // A cancel that came between the check above and here found no entry to resume.
                guard !Task.isCancelled else {
                    unsafe continuation.resume(returning: true)
                    return
                }

                // Valid by the discipline on `sleepers`: thread context, and no switch in the call.
                ticket.id = unsafe sleepers.file(continuation, untilTick: dueTick)
            }
        } onCancel: {
            resumeCancelled(ticket)
        }

        if cancelled {
            throw CancellationError()
        }
    }

    /// Suspends the calling task for `duration` at least, rounded up to whole ticks.
    ///
    /// - Throws: `CancellationError` when the task is cancelled before or during the sleep.
    static func sleep(for duration: Duration) async throws(CancellationError) {
        try await sleep(ticks: ticks(in: duration))
    }

    /// Resumes every task due at or before `tick`, after taking them all off the list. Called by
    /// the scheduler before every switch.
    static func wakeDue(atTick tick: UInt64) {
        // Valid by the discipline on `sleepers`: thread context, and no switch in the call. The
        // check first keeps the common case, nobody due, from allocating.
        guard let nextDue = unsafe sleepers.nextDueTick, nextDue <= tick else {
            return
        }

        let due = unsafe sleepers.takeDue(atTick: tick)

        for unsafe continuation in unsafe due {
            unsafe continuation.resume(returning: false)
        }
    }

    /// The number of whole ticks that cover `duration`; zero for a negative one.
    static func ticks(in duration: Duration) -> UInt64 {
        let (seconds, attoseconds) = duration.components

        guard seconds >= 0, seconds > 0 || attoseconds > 0 else {
            return 0
        }

        let partTicks = (attoseconds + attosecondsPerTick - 1) / attosecondsPerTick
        return UInt64(seconds) * BootTicks.ticksPerSecond + UInt64(partTicks)
    }

    /// A sleep's cancellation handler: resumes the sleeper with `true` if its entry is still filed.
    private static func resumeCancelled(_ ticket: Ticket) {
        Scheduler.requireThreadContext()

        // Valid by the discipline on `sleepers`. Whoever takes the entry out resumes it: the clock
        // or this handler, once.
        guard let id = ticket.id, let continuation = unsafe sleepers.remove(id) else {
            return
        }

        unsafe continuation.resume(returning: true)
    }
}
