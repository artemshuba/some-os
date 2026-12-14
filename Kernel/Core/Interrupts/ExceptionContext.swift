import Arch
import Support
import Synchronization

/// Whether each core is handling an exception: an interrupt, a fault or a panic.
///
/// The kernel heap refuses to allocate or free while the calling core's is set: an interrupt
/// handler that allocated would race thread context for the heap, which has no lock, and a fault or
/// a panic may have stopped the heap half-way through a change. The interrupt entry point sets it
/// for the interrupt's duration; `kernelFault` and `panic` set it for good, as they never return.
enum ExceptionContext {
    /// One bit for each core, ``Support/CoreIndex/bit``, set while that core handles an exception.
    ///
    /// An `Atomic` so thread context and the handlers of every core share it with no exemption.
    /// Each core sets and clears only its own bit, in one atomic operation, so no core loses
    /// another's. A core's handlers cannot nest an interrupt inside an interrupt, so a bit is
    /// enough; a fault or panic inside a handler sets it again and never leaves.
    private static let active = Atomic<UInt8>(0)

    /// The calling core's bit; every bit on a core the kernel does not number. Such a core runs
    /// only to panic (``Arch/Machine/verifyStartState()`` refuses it), and its panic must still
    /// print, so this does not trap.
    private static var callingCoreBits: UInt8 {
        Machine.coreIndex(ofAffinity: Machine.coreAffinity)?.bit ?? UInt8.max
    }

    /// Whether the calling core is handling an exception now.
    ///
    /// - Context: Any.
    static var isActive: Bool {
        active.load(ordering: .relaxed) & callingCoreBits != 0
    }

    /// Marks the start of an exception's handling on the calling core.
    ///
    /// - Context: Interrupt, fault or panic, as its first step.
    static func enter() {
        active.bitwiseOr(callingCoreBits, ordering: .relaxed)
    }

    /// Marks the end of an interrupt's handling on the calling core, just before it returns.
    ///
    /// - Context: Interrupt, as its last step.
    static func leave() {
        active.bitwiseAnd(~callingCoreBits, ordering: .relaxed)
    }
}
