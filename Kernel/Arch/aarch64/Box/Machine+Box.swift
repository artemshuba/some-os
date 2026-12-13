import ArchAssembly
import Support

extension Machine {
    /// Runs the box of `space` at EL0 from `registers` until it takes an exception, and says why it
    /// stopped, with its registers back in `registers`.
    ///
    /// The box's interrupts are not served here. One that came while the box ran is taken again at
    /// EL1 the moment this function's assembly restores the thread's interrupt mask, and served by
    /// the kernel's own interrupt path, before this returns ``BoxStop/interrupt``.
    ///
    /// - Context: Thread, the box's own, with interrupts unmasked. Returns with the box's tree still
    ///   active, which maps the kernel as its own does.
    public static func runBox(_ space: borrowing BoxAddressSpace, from registers: BoxRegisters) -> BoxStop {
        let reason = arch_run_box(registers.frameAddress, space.tableBase)

        guard reason == UInt64(BOX_STOPPED_SYNCHRONOUS) else {
            return .interrupt
        }

        let exception = BoxException(
            syndrome: registers.syndrome, faultAddress: registers.faultAddress,
            programCounter: registers.programCounter)

        switch exception {
        case .call: return .call
        case .fault(let fault): return .fault(fault)
        }
    }
}
