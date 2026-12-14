import Arch
import Support
import _Concurrency

/// How a task sleeps: for a number of the timer's ticks, or for a duration measured on the hardware
/// counter.
///
/// A sleeping task's continuation is filed on one of two lists: under the tick it is due, for
/// ``sleep(ticks:)``, or under the count of the system counter it is due, for ``sleep(for:)``. The
/// interrupt handler only counts ticks; in thread context, before every switch, the scheduler calls
/// ``wakeDue(atTick:)``, which takes the due continuations off both lists and only then resumes
/// each, which enqueues the task's next job. A task therefore wakes at the scheduler's first turn
/// after it is due, as a thread does.
///
/// A duration is not turned into ticks: the tick under way is partly over, and after a stall the
/// timer delivers ticks close together, so a count of ticks can end a sleep early. The deadline on
/// the counter cannot; the tick is only when it is looked at.
///
/// Swift's own `Task.sleep` and `ContinuousClock` are unavailable in Embedded Swift 6.4.3;
/// `Task.sleep(for:)` in `Task+KernelClock.swift` gives kernel code the standard spelling over this.
///
/// - Context: Thread; every operation panics in any other.
enum KernelClock {
    /// What a sleeping task leaves behind: resumed with whether the sleep was cancelled.
    private typealias Sleeper = UnsafeContinuation<Bool, Never>

    /// Which list a sleep is filed on, and so what its due moment counts.
    private enum Measure {
        /// Ticks the timer delivered.
        case ticks

        /// Counts of the system counter.
        case counter
    }

    /// What a sleep's cancellation handler needs from its operation: the entry it filed and on
    /// which list. A class, so both closures share it.
    ///
    /// Unchecked: the operation and the cancellation handler both run in thread context under
    /// the kernel lock. Neither switches threads while reading or writing the ticket.
    private final class Ticket: @unchecked Sendable {
        /// The list the entry goes on.
        let measure: Measure

        /// The filed entry; nil until the operation filed it.
        var id: TaskSleepers<Sleeper>.ID?

        init(on measure: Measure) {
            self.measure = measure
        }
    }

    /// The tasks sleeping for a number of ticks, by the tick they are due.
    ///
    /// Exempt by hand: thread context only, and never across a switch, as `queue` in `Scheduler`.
    nonisolated(unsafe) private static var tickSleepers = unsafe TaskSleepers<Sleeper>()

    /// The tasks sleeping for a duration, by the count of the system counter they are due.
    ///
    /// Exempt by hand, as ``tickSleepers`` is.
    nonisolated(unsafe) private static var counterSleepers = unsafe TaskSleepers<Sleeper>()

    /// How many tasks sleep now, on both lists.
    static var sleeperCount: Int {
        Scheduler.requireThreadContext()

        // Valid by the discipline on the lists: reads in thread context.
        return unsafe tickSleepers.count + counterSleepers.count
    }

    /// Suspends the calling task for `ticks` ticks of the timer at least, or until it is cancelled.
    /// Zero ticks still suspends, until the next turn of the scheduler.
    ///
    /// - Throws: `CancellationError` when the task is cancelled before or during the sleep.
    static func sleep(ticks: UInt64) async throws(CancellationError) {
        let (dueTick, overflowed) = InterruptPath.tickCount.addingReportingOverflow(ticks)
        try await sleep(until: overflowed ? UInt64.max : dueTick, by: .ticks)
    }

    /// Suspends the calling task for `duration` at least, by the system counter, or until it is
    /// cancelled. A duration too long to count never ends but by cancellation; zero or less still
    /// suspends, until the next turn of the scheduler.
    ///
    /// - Throws: `CancellationError` when the task is cancelled before or during the sleep.
    static func sleep(for duration: Duration) async throws(CancellationError) {
        let (seconds, attoseconds) = duration.components
        let counts = CounterSpan.counts(
            seconds: seconds, attoseconds: attoseconds, countsPerSecond: Machine.counterFrequency)
        try await sleep(until: CounterSpan.deadline(from: Machine.readCounter(), adding: counts), by: .counter)
    }

    /// Resumes every task due, by `tick` or by the counter now, after taking them all off their
    /// lists. Called by the scheduler before every switch; reads the counter only when a task sleeps
    /// by it.
    static func wakeDue(atTick tick: UInt64) {
        Scheduler.requireThreadContext()

        // Valid by the discipline on the lists: thread context, which the check above made sure of,
        // and no switch in the call.
        unsafe resume(takeDue(from: &tickSleepers, at: tick))

        guard unsafe counterSleepers.nextDue != nil else {
            return
        }

        unsafe resume(takeDue(from: &counterSleepers, at: Machine.readCounter()))
    }

    /// Suspends the calling task until `moment` on the list `measure` names, or until it is
    /// cancelled.
    private static func sleep(until moment: UInt64, by measure: Measure) async throws(CancellationError) {
        guard !Task.isCancelled else {
            throw CancellationError()
        }

        let ticket = Ticket(on: measure)

        let cancelled = await withTaskCancellationHandler {
            await unsafe withUnsafeContinuation { (sleeper: Sleeper) in
                // A cancel that came between the check above and here found no entry to resume.
                guard !Task.isCancelled else {
                    unsafe sleeper.resume(returning: true)
                    return
                }

                // Valid by the discipline on the lists: thread context, and no switch in the call.
                switch measure {
                case .ticks:
                    ticket.id = unsafe tickSleepers.file(sleeper, until: moment)
                case .counter:
                    ticket.id = unsafe counterSleepers.file(sleeper, until: moment)
                }
            }
        } onCancel: {
            resumeCancelled(ticket)
        }

        if cancelled {
            throw CancellationError()
        }
    }

    /// The sleepers of `list` due at or before `moment`, taken off it; none, without allocating,
    /// when the earliest is not due.
    private static func takeDue(from list: inout TaskSleepers<Sleeper>, at moment: UInt64) -> [Sleeper] {
        // Valid: the list is the caller's, borrowed for the call, under its discipline.
        guard let nextDue = unsafe list.nextDue, nextDue <= moment else {
            return unsafe []
        }

        return unsafe list.takeDue(at: moment)
    }

    /// Resumes each of `sleepers` as woken, not cancelled.
    private static func resume(_ sleepers: [Sleeper]) {
        for unsafe sleeper in unsafe sleepers {
            unsafe sleeper.resume(returning: false)
        }
    }

    /// A sleep's cancellation handler: resumes the sleeper with `true` if its entry is still filed.
    private static func resumeCancelled(_ ticket: Ticket) {
        Scheduler.requireThreadContext()

        guard let id = ticket.id else {
            return
        }

        // Valid by the discipline on the lists. Whoever takes the entry out resumes it: the clock or
        // this handler, once.
        let removed: Sleeper?

        switch ticket.measure {
        case .ticks:
            unsafe removed = tickSleepers.remove(id)
        case .counter:
            unsafe removed = counterSleepers.remove(id)
        }

        if let sleeper = unsafe removed {
            unsafe sleeper.resume(returning: true)
        }
    }
}
