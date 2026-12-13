/// Where a thread that is not on the CPU left off.
///
/// It names the thread's context word, which holds the stack pointer the last switch away from the
/// thread saved; the registers the thread needs back lie just below that stack pointer. The word is
/// at the top of the thread's stack, or in the kernel's data for the boot thread, so it never
/// moves, and the context is only its address.
///
/// Made by ``Machine/makeContext(on:entry:)`` or ``Machine/adoptBootContext()``, used by
/// ``Machine/switchContext(from:to:)``. A plain value, so the scheduler can read both contexts of a
/// switch and let go of the threads before it: a reference held across the switch would stay on a
/// finished thread's stack for ever.
///
/// - Context: Any. Holds a value only.
public struct ThreadContext: Sendable {
    /// The address of the context word.
    let word: UInt64
}
