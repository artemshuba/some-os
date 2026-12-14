/// The stub of the thread half of `Machine` (`Kernel/Arch/aarch64/Threads/Machine+Threads.swift`).
extension Machine {
    public static func makeContext(
        on stack: borrowing ThreadStack,
        entry: @convention(c) () -> Void
    ) -> ThreadContext {
        notHosted()
    }

    public static func adoptBootContext() -> ThreadContext {
        notHosted()
    }

    public static func switchContext(from current: ThreadContext, to next: ThreadContext) {
        notHosted()
    }

    public static func calleeSavedRegistersSurvive(_ call: @convention(c) () -> Void) -> Bool {
        notHosted()
    }
}
