import ArchAssembly
import Support

extension Machine {
    /// A context that, the first time it is switched to, calls `entry` on `stack` with interrupts as
    /// the switch found them: unmasked, since every switch runs in thread context.
    ///
    /// `entry` must never return; if it does, the kernel stops with a breakpoint fault.
    ///
    /// - Context: Thread. Writes the top of `stack`, which no thread runs on yet.
    public static func makeContext(
        on stack: borrowing ThreadStack,
        entry: @convention(c) () -> Void
    ) -> ThreadContext {
        ThreadContext(word: arch_make_context(stack.addresses.upperBound.rawValue, entry))
    }

    /// The context of the code running now, on the boot stack, which `kernel.ld` already gives a
    /// guard page. Its context word is filled in by the first switch away from it.
    ///
    /// - Context: Thread, once: there is one boot thread.
    public static func adoptBootContext() -> ThreadContext {
        ThreadContext(word: arch_boot_context_word())
    }

    /// Saves the running code in `current` and resumes the thread of `next`. Returns when a later
    /// switch resumes `current`.
    ///
    /// Saves exactly what a function call must preserve, on the running stack; see `context.S`.
    ///
    /// - Context: Thread, interrupts unmasked. `current` is the context of the code running now and
    ///   `next` that of a thread not running, made by ``makeContext(on:entry:)`` or saved by an
    ///   earlier switch.
    public static func switchContext(from current: ThreadContext, to next: ThreadContext) {
        arch_switch_context(current.word, next.word)
    }

    /// Whether `call` keeps the registers a call must keep (AAPCS64): x19 to x28 and d8 to d15 are
    /// filled with values that depend on the running stack, and must hold them when `call` returns.
    /// A `call` that switches threads checks that the switch saves and restores them; see
    /// `register-check.S`.
    ///
    /// - Context: Thread.
    public static func calleeSavedRegistersSurvive(_ call: @convention(c) () -> Void) -> Bool {
        arch_check_callee_saved(call) == 0
    }
}
