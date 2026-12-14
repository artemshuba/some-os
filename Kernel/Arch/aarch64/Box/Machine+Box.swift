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
    /// It returns with the kernel's own tree active again. The box's thread may next run on another
    /// core, and its box may end there; a core that kept the box's tree would then walk tables that
    /// were given back. The box's entries in the TLB are tagged with its identifier, so the switch
    /// back needs no invalidation.
    ///
    /// - Context: Thread, the box's own, with interrupts unmasked.
    public static func runBox(_ space: borrowing BoxAddressSpace, from registers: BoxRegisters) -> BoxStop {
        let reason = arch_run_box(registers.frameAddress, space.tableBase)
        arch_set_translation_table_base(LiveTranslation.kernelTableBase)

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
