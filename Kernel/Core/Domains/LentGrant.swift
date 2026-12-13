/// A typed domain's grant, kept by the kernel and lent to the domain's first task.
///
/// The domain borrows it for as long as it runs, so it cannot give away what it holds: the kernel
/// keeps it, and a restart can lend it again. A class, so the domain's first task can borrow it
/// across its suspensions; immutable and holding only capabilities, so it may cross to the task.
final class LentGrant<Grant: ~Copyable & Sendable>: Sendable {
    /// The capabilities.
    let grant: Grant

    init(_ grant: consuming Grant) {
        self.grant = grant
    }
}
