import Arch
import Support
import someOS

/// A clock, as the kernel holds it for typed domains: how it is read, and the waits that end when a
/// moment on it comes.
///
/// Any number of slots may reach one clock, so the domains that share the machine's counter share
/// one. What reads it is its maker's: a kernel test gives time of its own.
///
/// A sleeping task's waker lies here. A wait on a channel with a deadline leaves its waker in the
/// channel alone, and here only the channel's slot and the wait's id: when the moment comes, the
/// channel is asked to end that wait, and does nothing when it ended already. So no task is woken
/// twice, whichever comes first.
///
/// The scheduler looks at the clocks with waits before every switch (``wakeDue()``), so a wait ends
/// at the first switch after its moment. It lives in the kernel's heap; the wakers point into their
/// domain's arena, so a holder's end drops its own before the arena goes.
///
/// - Context: Thread, as kernel code.
final class DomainClock {
    /// What ends when a moment comes.
    private enum Waiting {
        /// The sleep of a task, which this wakes.
        case sleeper(TaskWaker)

        /// The wait with the entry's id on what this slot reaches.
        case wait(on: SlotID)
    }

    /// Reads the clock: nanoseconds since its start, never less than before.
    private let readNanoseconds: () -> UInt64

    /// The waits, by the moment they end.
    private var waits = TaskSleepers<ChannelWaiter<Waiting>>()

    /// The time now, in nanoseconds since the clock's start.
    var now: UInt64 {
        readNanoseconds()
    }

    /// How many waits the clock is to end, sleeps included.
    var waitCount: Int {
        waits.count
    }

    /// A clock that `readNanoseconds` reads, which must never give less than it gave before.
    init(reading readNanoseconds: @escaping () -> UInt64) {
        self.readNanoseconds = readNanoseconds
    }

    /// A clock over the machine's system counter, which every core reads alike.
    static func overSystemCounter() -> DomainClock {
        DomainClock {
            CounterSpan.nanoseconds(ofCounts: Machine.readCounter(), countsPerSecond: Machine.counterFrequency)
        }
    }

    /// Ends every wait whose moment has come, on every clock that has waits. Called by the scheduler
    /// before every switch; reads no clock when nobody waits for one.
    static func wakeDue() {
        for clock in DomainRegistry.clocksWaitedOn {
            clock.endDueWaits()
        }
    }

    // MARK: - Waiting

    /// Registers a task of `holder` sleeping until `moment`.
    func sleep(_ waker: TaskWaker, id: UInt64, heldBy holder: SlotHolder, until moment: ClockInstant) {
        file(ChannelWaiter(id: id, holder: holder, waiter: .sleeper(waker)), until: moment)
    }

    /// Has the wait `id` of a task of `holder`, on what `slot` reaches, end at `moment`.
    func end(_ id: UInt64, on slot: SlotID, heldBy holder: SlotHolder, at moment: ClockInstant) {
        file(ChannelWaiter(id: id, holder: holder, waiter: .wait(on: slot)), until: moment)
    }

    /// Takes the wait `id` out: wakes its task if it sleeps here, and only forgets the deadline of a
    /// wait on something else. Does nothing when its moment came already.
    func cancelWait(id: UInt64) {
        let cancelled = waits.removeAll { $0.id == id }
        stopBeingLookedAtIfIdle()

        for case .sleeper(let waker) in cancelled.map({ $0.waiter }) {
            waker.wake()
        }
    }

    /// Forgets the waits of `holder`, which has ended, without waking its tasks.
    func dropWaits(heldBy holder: SlotHolder) {
        waits.removeAll { $0.holder == holder }
        stopBeingLookedAtIfIdle()
    }

    /// Files `waiter` under `moment`, and has the scheduler look at the clock from the first wait on.
    private func file(_ waiter: ChannelWaiter<Waiting>, until moment: ClockInstant) {
        if waits.count == 0 {
            DomainRegistry.startLooking(at: self)
        }

        waits.file(waiter, until: moment.nanoseconds)
    }

    /// Takes every wait whose moment has come out of the list, and only then ends each.
    private func endDueWaits() {
        let moment = now

        guard let nextDue = waits.nextDue, nextDue <= moment else {
            return
        }

        let due = waits.takeDue(at: moment)
        stopBeingLookedAtIfIdle()

        for waiter in due {
            switch waiter.waiter {
            case .sleeper(let waker):
                waker.wake()

            case .wait(on: let slot):
                // The slot stays open while its holder's task waits on it.
                DomainRegistry.content(ofAnyHolder: slot)?.cancelWait(id: waiter.id)
            }
        }
    }

    /// Has the scheduler pass the clock over once it has no waits.
    private func stopBeingLookedAtIfIdle() {
        if waits.count == 0 {
            DomainRegistry.stopLooking(at: self)
        }
    }
}
