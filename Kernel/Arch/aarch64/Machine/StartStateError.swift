/// Why the machine cannot run the kernel as it was started.
public enum StartStateError: Error, Equatable {
    /// The CPU entered the kernel at an exception level other than EL1. Nothing can be done about it
    /// at run time; the caller stops the kernel.
    case unsupportedExceptionLevel

    /// The zeroed data, `.bss`, did not read as zero when Swift started: the boot stub did not
    /// clear all of it. Swift's globals cannot be trusted; the caller stops the kernel.
    case zeroedDataNotCleared

    /// One of the memory routines the compiler calls on its own, `memset`, `memcpy` or `memmove`,
    /// gave a wrong result. Any code may be miscompiled into wrong copies; the caller stops the
    /// kernel.
    case compilerRuntimeBroken

    /// The violated expectation, in words for a panic message.
    public var reason: StaticString {
        switch self {
        case .unsupportedExceptionLevel:
            "the kernel must start at EL1"
        case .zeroedDataNotCleared:
            "the zeroed data was not cleared before Swift ran"
        case .compilerRuntimeBroken:
            "the compiler's memory routines do not work"
        }
    }
}
