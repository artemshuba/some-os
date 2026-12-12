import Synchronization

/// Whether the CPU is handling an exception: an interrupt, a fault or a panic.
///
/// The kernel heap refuses to allocate or free while it is set: an interrupt handler that allocated
/// would race thread context for the heap, which has no lock, and a fault or a panic may have
/// stopped the heap half-way through a change. The interrupt entry point sets it for the
/// interrupt's duration; `kernelFault` and `panic` set it for good, as they never return.
enum ExceptionContext {
    /// Whether an exception is being handled.
    ///
    /// An `Atomic` so thread context and the handlers share it with no exemption. The handlers
    /// cannot nest an interrupt inside an interrupt, so a flag is enough; a fault or panic inside a
    /// handler sets it again and never leaves.
    private static let active = Atomic<Bool>(false)

    /// Whether the CPU is handling an exception now.
    ///
    /// - Context: Any.
    static var isActive: Bool {
        active.load(ordering: .relaxed)
    }

    /// Marks the start of an exception's handling.
    ///
    /// - Context: Interrupt, fault or panic, as its first step.
    static func enter() {
        active.store(true, ordering: .relaxed)
    }

    /// Marks the end of an interrupt's handling, just before it returns.
    ///
    /// - Context: Interrupt, as its last step.
    static func leave() {
        active.store(false, ordering: .relaxed)
    }
}
