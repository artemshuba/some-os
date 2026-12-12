/// One of the four privilege levels of an AArch64 CPU, from the least privileged up.
///
/// The raw value is the level's number as `CurrentEL.EL`, bits 3:2, reports it: `0b00` for EL0 up
/// to `0b11` for EL3 (Arm DDI 0487 M.d, C5.2.2).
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
