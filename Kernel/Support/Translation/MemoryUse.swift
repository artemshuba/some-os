/// What a stretch of mapped memory is for: the kernel's whole permission model.
///
/// Every mapping names one case, and the case decides the memory type and every permission bit of
/// its descriptor (``TranslationDescriptor``). No case is both writable and executable, so there
/// is no way to ask for such a mapping; `SCTLR_EL1.WXN` backs that in hardware (Arm DDI 0487 M.d,
/// D8.4.1.2.4).
///
/// The first four are the kernel's: reachable from EL1 only, never executable at EL0, and global,
/// so they sit unchanged in every box's tables. The three `box` cases are a box's, at EL0: never
/// executable at EL1, and tagged with the box's address space identifier (`nG`), so switching boxes
/// needs no TLB flush.
public enum MemoryUse: Equatable, Sendable {
    /// Normal memory the kernel executes and reads, never writes: its code.
    case code

    /// Normal memory the kernel reads, never writes or executes: its constants and the device tree.
    case constants

    /// Normal memory the kernel reads and writes, never executes: its data, stacks and free RAM.
    case data

    /// Device memory the kernel reads and writes, never executes: a device's registers.
    case device

    /// Normal memory a box executes and reads, never writes: its code.
    case boxCode

    /// Normal memory a box reads, never writes or executes: its constants.
    case boxConstants

    /// Normal memory a box reads and writes, never executes: its data, heap and stack.
    case boxData
}
