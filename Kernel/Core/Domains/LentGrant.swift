/// A typed domain's grant, kept by the kernel and lent to the domain's first task.
///
/// The domain borrows it for as long as it runs, so it cannot give away what it holds: the kernel
/// keeps it, and a restart can lend it again. The grant lies in a block of the kernel's heap that
/// this object owns, and the domain's first task holds only a ``Lease``, a pointer to it: a task
/// lives in the domain's arena, which a fault may discard unreleased, so it must hold no counted
/// reference to anything of the kernel's (``OwnCode``).
///
/// A class: the kernel's record of the grant has one owner, the domain's thread, and the block goes
/// when it does.
@safe final class LentGrant<Grant: ~Copyable & Sendable> {
    /// The grant as the domain's first task borrows it: a pointer, uncounted.
    ///
    /// Sendable by hand: the grant is Sendable and never changes, and its ``LentGrant`` keeps it for
    /// longer than the task lives, as the domain's thread holds that until the domain has ended.
    @safe struct Lease: @unchecked Sendable {
        /// The grant's block.
        private let grant: UnsafePointer<Grant>

        fileprivate init(_ grant: UnsafePointer<Grant>) {
            unsafe self.grant = grant
        }

        /// Calls `body` with the grant.
        func borrow(_ body: (borrowing Grant) async -> Void) async {
            // Valid by the discipline on `Lease`.
            await body(unsafe grant.pointee)
        }
    }

    /// The grant's block.
    private let storage: UnsafeMutablePointer<Grant>

    /// The grant, to lend to the domain's first task.
    var lease: Lease {
        unsafe Lease(storage)
    }

    init(_ grant: consuming Grant) {
        unsafe storage = UnsafeMutablePointer<Grant>.allocate(capacity: 1)
        unsafe storage.initialize(to: grant)
    }

    deinit {
        unsafe storage.deinitialize(count: 1)
        unsafe storage.deallocate()
    }
}
