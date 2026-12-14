import Drivers
import Support
import SwiftOS

/// A device's interrupt line, as the kernel holds it for a driver domain: the line, whether its
/// driver armed it, whether it interrupted since, and the tasks that wait for it.
///
/// The line is disabled at the controller except between an arming and the interrupt that follows,
/// which the handler disables it at. The interrupt reaches here at a switch (``deliverPending()``):
/// an armed line is marked fired and wakes its waiters, which then take it. An interrupt of a line
/// nobody armed, one that came as its holder ended, is dropped.
///
/// It lives in the kernel's heap, as the waiters' storage does; the waiters' wakers point into their
/// domain's arena, so a holder's end drops its own before the arena goes (``reset(droppingWaitersOf:)``).
///
/// - Context: Thread, as kernel code.
final class DeviceLine {
    /// The line's bit in the set of pending lines.
    let pendingBit: UInt64

    /// How many times its drivers have armed the line. The handler takes at most one interrupt of
    /// the line for each, since it disables the line at the first.
    private(set) var armings: UInt64 = 0

    /// The line.
    private let line: InterruptLine

    /// Whether the driver enabled the line and its interrupt has not come yet.
    private var isArmed = false

    /// Whether the line interrupted while armed, and its driver has not taken the interrupt yet.
    private var hasFired = false

    /// The tasks waiting for the interrupt, first to wait first.
    private var waiters: [ChannelWaiter<TaskWaker>] = []

    /// Whether the line is at rest: disabled at the controller, not armed, nothing fired and nobody
    /// waiting. Every line is when no domain holds it.
    var isAtRest: Bool {
        !isArmed && !hasFired && waiters.isEmpty && !InterruptPath.isEnabled(line)
    }

    /// Adopts `line` for driver domains: routed to the boot core, disabled.
    init(adopting line: consuming InterruptLine) {
        InterruptPath.adopt(line)
        pendingBit = InterruptPath.pendingBit(of: line)
        self.line = line
        DomainRegistry.adopt(self)
    }

    /// Wakes the waiters of every adopted line that interrupted since the last call. Called by the
    /// scheduler before every switch.
    static func deliverPending() {
        let pending = InterruptPath.takePendingLines()

        guard pending != 0 else {
            return
        }

        for line in DomainRegistry.lines(pendingIn: pending) {
            line.deliver()
        }
    }

    // MARK: - The driver's operations

    /// Arms the line: enables it at the controller, so its next interrupt is delivered.
    func arm() {
        isArmed = true
        armings += 1
        InterruptPath.enable(line)
    }

    /// Takes the interrupt that fired since the line was armed; false when none has.
    func take() -> Bool {
        defer { hasFired = false }
        return hasFired
    }

    /// Registers a task of `holder` waiting for the interrupt, or wakes it at once when it fired
    /// meanwhile.
    func wait(_ waker: TaskWaker, id: UInt64, heldBy holder: SlotHolder) {
        guard !hasFired else {
            waker.wake()
            return
        }

        waiters.append(ChannelWaiter(id: id, holder: holder, waiter: waker))
    }

    /// Wakes the waiting task `id`, taken out of the queue; does nothing when it was woken already.
    func cancelWait(id: UInt64) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else {
            return
        }

        waiters.remove(at: index).waiter.wake()
    }

    // MARK: - The kernel's

    /// Returns the line to rest as its holder ends a life: forgets that holder's waiting tasks
    /// without waking them, as their arena is about to go, and disables the line, so no interrupt
    /// comes until the next life arms it.
    func reset(droppingWaitersOf holder: SlotHolder) {
        waiters.removeAll { $0.holder == holder }
        quiet()
    }

    /// Returns the line to rest as its slot closes: disables it and wakes its waiting tasks, which
    /// then find the slot closed.
    func close() {
        let waking = waiters
        waiters = []
        quiet()

        for waiter in waking {
            waiter.waiter.wake()
        }
    }

    /// Marks the armed line fired and wakes its waiters; does nothing for a line nobody armed.
    private func deliver() {
        guard isArmed else {
            return
        }

        isArmed = false
        hasFired = true

        let waking = waiters
        waiters = []

        for waiter in waking {
            waiter.waiter.wake()
        }
    }

    /// Disables the line and forgets that it was armed or fired.
    private func quiet() {
        InterruptPath.disable(line)
        isArmed = false
        hasFired = false
    }
}
