/// A task waiting on one side of a channel, or for a device's interrupt: how to wake it, the id its
/// cancellation names, and the holder it waits for, whose end drops it.
public struct ChannelWaiter<Waiter> {
    /// The id a cancellation finds the waiter by.
    public let id: UInt64

    /// The domain the waiting task belongs to.
    public let holder: SlotHolder

    /// What wakes the task.
    public let waiter: Waiter

    public init(id: UInt64, holder: SlotHolder, waiter: Waiter) {
        self.id = id
        self.holder = holder
        self.waiter = waiter
    }
}
