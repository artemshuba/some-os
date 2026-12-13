import ArchAssembly

/// The registers a box sets at EL0 that the kernel has too, as they read now: FPCR, FPSR and
/// TPIDR_EL0.
///
/// The CPU has one of each, which neither an exception nor the thread switch saves. `arch_run_box`
/// keeps the kernel's values while a box runs and gives them back when the box stops, so kernel
/// code always reads its own; the boot checks it with this.
///
/// - Context: Any, at EL1.
public struct SharedRegisters: Equatable {
    /// FPCR: the rounding mode, flush-to-zero and default NaN, and the exception trap enables.
    public let floatingPointControl: UInt64

    /// FPSR: the cumulative exception flags, and the saturation flag.
    public let floatingPointStatus: UInt64

    /// TPIDR_EL0: a word EL0 can read and write, which a C library keeps its thread pointer in.
    public let threadWord: UInt64

    /// The registers as they read on this CPU now.
    public static var current: SharedRegisters {
        SharedRegisters(
            floatingPointControl: arch_read_floating_point_control(),
            floatingPointStatus: arch_read_floating_point_status(),
            threadWord: arch_read_thread_word())
    }
}
