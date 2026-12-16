/// A task's wait on one side of a channel, or on an interrupt line: it suspends until the other side
/// changes the channel, or the line interrupts, or until it is cancelled.
package enum ChannelWait {
    /// Suspends the running task until the kernel wakes it from `side` of what `slot` names, then
    /// returns, for the caller to try again.
    ///
    /// - Throws: ``ChannelError/cancelled`` when the task was cancelled, before or during the wait.
    package static func suspend(_ side: WaitSide, on slot: SlotName) async throws(ChannelError) {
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

                services.wait(waker, id: id, side, on: slot)
            }
        } onCancel: {
            services.cancelWait(id: id, on: slot)
        }

        if Task.isCancelled {
            throw .cancelled
        }
    }
}
