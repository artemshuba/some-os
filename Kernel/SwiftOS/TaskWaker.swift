/// What wakes a task suspended in a channel wait: its continuation, fenced.
///
/// The kernel's channel holds one per waiting task and hands it back exactly once, to wake the task
/// or, for a task whose domain has ended, never. Resuming a continuation twice is undefined, and
/// that rule is the channel's: it takes a waiter out of its queue before it hands it back.
@safe
package struct TaskWaker: Sendable {
    /// The suspended task's continuation.
    private let continuation: UnsafeContinuation<Void, Never>

    package init(_ continuation: UnsafeContinuation<Void, Never>) {
        unsafe self.continuation = continuation
    }

    /// Wakes the task: its job is enqueued, and runs on its domain's thread.
    package func wake() {
        // Valid by the channel's rule: each waker is handed back once.
        unsafe continuation.resume()
    }
}
