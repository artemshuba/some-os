/// A task's wait on one side of a channel: it suspends until the other side changes the channel, or
/// until it is cancelled.
package enum ChannelWait {
    /// Suspends the running task until the kernel wakes it from `side` of the channel `slot` names,
    /// then returns, for the caller to try again.
    ///
    /// - Throws: ``ChannelError/cancelled`` when the task was cancelled, before or during the wait.
    package static func suspend(_ side: WaitSide, on slot: SlotName) async throws(ChannelError) {
        let services = KernelLink.services
        let id = services.newWaitID()

        // Nothing runs between the caller finding the channel full or empty and the registration:
        // one CPU, and no domain's code is preempted.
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
