/// Why the machine cannot run the kernel as it was started.
public enum StartStateError: Error, Equatable {
    /// The CPU entered the kernel at an exception level other than EL1. Nothing can be done about it
    /// at run time; the caller stops the kernel.
    case unsupportedExceptionLevel

    /// The boot core's `MPIDR_EL1` names a core the kernel does not number (`Machine+Cores.swift`):
    /// its fault path could not find its own stack.
    case bootCoreOutsideLimit

    /// The zeroed data, `.bss`, did not read as zero when Swift started: the boot stub did not
    /// clear all of it. Swift's globals cannot be trusted; the caller stops the kernel.
    case zeroedDataNotCleared

    /// One of the memory routines the compiler calls on its own, `memset`, `memcpy` or `memmove`,
    /// gave a wrong result. Any code may be miscompiled into wrong copies; the caller stops the
    /// kernel.
    case compilerRuntimeBroken

    /// Stage 1 translation is off: the boot stub did not turn the MMU on. Nothing the kernel maps
    /// applies; the caller stops the kernel.
    case translationOff

    /// The data or the instruction cache is off, which the boot stub turns on with translation.
    case cachesOff

    /// `SCTLR_EL1.WXN` is clear, so memory the kernel can write could also be executed.
    case writableMemoryCanExecute

    /// `TCR_EL1` does not describe the regime the boot stub set up: a 48-bit lower half with the
    /// 4 KiB granule, a closed upper half and 8-bit address space identifiers.
    case unexpectedTranslationControl

    /// `TTBR0_EL1` does not name the kernel's level 0 table with address space identifier zero.
    case unexpectedTableBase

    /// A part of the kernel's image, the device tree's window or a guard page is not mapped as the
    /// linker script lays it out, or a table holds an entry the kernel does not write.
    case imageProtectionWrong

    /// The violated expectation, in words for a panic message.
    public var reason: StaticString {
        switch self {
        case .unsupportedExceptionLevel:
            "the kernel must start at EL1"
        case .bootCoreOutsideLimit:
            "the boot core is outside the cores the kernel numbers"
        case .zeroedDataNotCleared:
            "the zeroed data was not cleared before Swift ran"
        case .compilerRuntimeBroken:
            "the compiler's memory routines do not work"
        case .translationOff:
            "the MMU is off"
        case .cachesOff:
            "the caches are off"
        case .writableMemoryCanExecute:
            "writable memory is executable"
        case .unexpectedTranslationControl:
            "the translation control is not what the boot stub set"
        case .unexpectedTableBase:
            "the translation table base is not the kernel's tables"
        case .imageProtectionWrong:
            "the kernel image is not protected as it was linked"
        }
    }
}
