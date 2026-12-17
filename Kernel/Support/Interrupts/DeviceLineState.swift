/// A device's interrupt line between its driver and the scheduler: whether the driver asked for an
/// interrupt, whether it came, and the driver's tasks that wait for it, without the waiting.
///
/// A task asks (``arm()``), looks (``take()``), and waits when there is nothing to take. Its code may be
/// preempted between the look and the wait while the interrupt comes, so ``wait(_:)`` looks for itself.
/// Whoever is handed waiters wakes them all: one interrupt stands for every cause the device has, and each
/// task looks for its own. Cancelling a wait leaves the line alone, so the next wait can take an interrupt
/// that arrived in the meantime.
///
/// - Context: Thread, one caller at a time. The state allocates, as arrays do.
public struct DeviceLineState<Waiter> {
    /// Where the line is between the driver and the scheduler.
    private enum Phase {
        /// The driver has no interrupt outstanding.
        case idle

        /// The driver asked for an interrupt and the scheduler has yet to deliver it.
        case armed

        /// The scheduler delivered an interrupt and the driver has yet to take it.
        case fired
    }

    /// Where the line is.
    private var phase = Phase.idle

    /// The tasks waiting for the interrupt, first to wait first.
    private var waiters: [ChannelWaiter<Waiter>] = []

    /// Whether nothing was asked for, nothing came and nobody waits.
    public var isAtRest: Bool { phase == .idle && waiters.isEmpty }

    public var waiterCount: Int { waiters.count }

    /// The state of a line at rest.
    public init() {}

    // MARK: - The driver's operations

    /// Asks for an interrupt. Returns whether the controller needs to enable the line: not when an interrupt
    /// was asked for already, or came and was not taken.
    public mutating func arm() -> Bool {
        guard phase == .idle else {
            return false
        }

        phase = .armed
        return true
    }

    /// Takes a delivered interrupt once, leaving the line idle until the driver asks again.
    public mutating func take() -> Bool {
        guard phase == .fired else {
            return false
        }

        phase = .idle
        return true
    }

    /// Registers a task waiting for the interrupt; hands it back to wake now instead, when no interrupt is
    /// to come: it came since the task looked, or nobody asked for one.
    public mutating func wait(_ waiter: ChannelWaiter<Waiter>) -> Waiter? {
        guard phase == .armed else {
            return waiter.waiter
        }

        waiters.append(waiter)
        return nil
    }

    /// Takes the waiter with id `id` out of the queue and hands it back, or nil when none has it: it was
    /// woken already.
    public mutating func cancelWait(id: UInt64) -> Waiter? {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else {
            return nil
        }

        return waiters.remove(at: index).waiter
    }

    // MARK: - The kernel's

    /// Records an interrupt, and hands back every task waiting for it, first to wait first; does nothing for
    /// a line nobody armed.
    public mutating func deliver() -> [Waiter] {
        guard phase == .armed else {
            return []
        }

        phase = .fired
        return takeWaiters()
    }

    /// Forgets that an interrupt was asked for or came, and every waiter of `holder`, without handing it
    /// back: the holder has ended, and its tasks will never run again.
    public mutating func reset(droppingWaitersOf holder: SlotHolder) {
        waiters.removeAll { $0.holder == holder }
        phase = .idle
    }

    /// Forgets that an interrupt was asked for or came, and hands back every task waiting, first to wait
    /// first, which will find the line gone.
    public mutating func close() -> [Waiter] {
        phase = .idle
        return takeWaiters()
    }

    /// An early scan can find used entries before the controller delivers the interrupt.
    /// Empties the queue and returns its waiters, first to wait first.
    public mutating func takeWaiters() -> [Waiter] {
        defer { waiters.removeAll() }
        return waiters.map { $0.waiter }
    }
}
