/// One of the four privilege levels of an AArch64 CPU, from the least privileged up.
///
/// The raw value is the level's number as `CurrentEL.EL` reports it (QEMU 11.1.4
/// target/arm/tcg/translate-a64.c, `ARM_CP_CURRENTEL`; Arm ARM, DDI 0487, not opened).
enum ExceptionLevel: UInt64 {
    /// EL0, where applications run.
    case el0 = 0

    /// EL1, where an operating system kernel runs.
    case el1 = 1

    /// EL2, where a hypervisor runs.
    case el2 = 2

    /// EL3, where the secure monitor runs.
    case el3 = 3
}
