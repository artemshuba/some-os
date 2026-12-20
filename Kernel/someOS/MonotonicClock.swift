/// The right to read one clock that never goes back, and to wait for a moment on it.
///
/// A capability: only the kernel makes one, and it cannot be copied; it may be sent, which moves
/// it. Dropping it closes it, and leaves the clock to whoever else holds a right to it.
///
/// A domain that waits for events until a deadline waits on the channel they come through, with
/// ``Receiver/receive(until:on:)``: one task, whose next wait may have an earlier deadline.
public struct MonotonicClock: ~Copyable, Transferable {
    /// The kernel's slot this capability names.
    package let slot: SlotName

    /// The capability for `slot`. Only the kernel makes one.
    package init(slot: SlotName) {
        self.slot = slot
    }

    deinit {
        KernelLink.services.close(slot)
    }

    /// A clock carries its own capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { clock, visit in visit(clock.slot) }
    }

    /// The moment now: never earlier than one read before.
    ///
    /// Traps when the calling domain does not hold the clock, which it does for as long as it has
    /// this value: no moment would be a true answer.
    public func now() -> ClockInstant {
        guard let nanoseconds = KernelLink.services.readClock(slot) else {
            preconditionFailure("a domain read a clock it does not hold")
        }

        return ClockInstant(nanoseconds: nanoseconds)
    }

    /// Suspends the calling task until `deadline` at the earliest, or until it is cancelled; returns
    /// at once when `deadline` has come already.
    ///
    /// The kernel looks at deadlines as it switches threads, so the task goes on somewhat after its
    /// deadline, never before it.
    ///
    /// - Throws: ``ClockError/cancelled`` when the task was cancelled, before or during the sleep,
    ///   ``ClockError/closed`` when the domain does not hold the clock.
    public func sleep(until deadline: ClockInstant) async throws(ClockError) {
        while true {
            guard !Task.isCancelled else {
                throw .cancelled
            }

            guard let nanoseconds = KernelLink.services.readClock(slot) else {
                throw .closed
            }

            guard ClockInstant(nanoseconds: nanoseconds) < deadline else {
                return
            }

            do {
                try await ChannelWait.suspend(.deadline(deadline), on: slot)
            } catch {
                throw .cancelled
            }
        }
    }
}
