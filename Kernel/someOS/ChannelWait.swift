/// A task's wait on one side of a channel, on an interrupt line or on a clock: it suspends until the
/// other side changes the channel, the line interrupts or the moment comes, or until it is cancelled.
package enum ChannelWait {
    /// Suspends the running task until the kernel wakes it from `side` of what `slot` names, then
    /// returns, for the caller to try again. `deadline`, if there is one, ends the wait too.
    ///
    /// The task is woken once, whatever comes first: only what `slot` names keeps its waker, and the
    /// deadline's clock ends the wait there. A wait that ended first leaves its deadline with the
    /// clock, so the task takes it back.
    ///
    /// - Throws: ``ChannelError/cancelled`` when the task was cancelled, before or during the wait.
    package static func suspend(
        _ side: WaitSide, on slot: SlotName, until deadline: WaitDeadline? = nil
    ) async throws(ChannelError) {
        let services = KernelLink.services
        let id = services.newWaitID()

        // A tick may preempt the domain between the caller finding the channel full or empty, or no
        // interrupt taken, and the registration, and another may change it meanwhile: the kernel
        // then wakes the task at once, and the caller tries again.
        await withTaskCancellationHandler {
            unsafe await withUnsafeContinuation { (continuation: UnsafeContinuation<Void, Never>) in
                let waker = unsafe TaskWaker(continuation)

                guard !Task.isCancelled else {
                    waker.wake()
                    return
                }

                services.wait(waker, id: id, side, on: slot, until: deadline)
            }
        } onCancel: {
            services.cancelWait(id: id, on: slot)
        }

        if let deadline {
            services.cancelWait(id: id, on: deadline.clock)
        }

        if Task.isCancelled {
            throw .cancelled
        }
    }
}
