#if SELFTEST_DELIBERATE_FAULT
    /// The stub of `DeliberateFault` (`Kernel/Arch/aarch64/Machine/DeliberateFault.swift`), for the
    /// self-test kernels only.
    public enum DeliberateFault {
        case readUnmapped
        case readNull
        case writeCode
        case executeData
        case overflowStack
    }
#endif
