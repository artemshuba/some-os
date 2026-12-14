import ArchAssembly
import Support

/// The cores: which one runs the caller, and starting the others.
///
/// A core is named by the affinity fields of its `MPIDR_EL1` (Arm DDI 0487 M.d, D24.2.128), which
/// the device tree repeats as each core's `reg`. The kernel numbers a core by its first field,
/// Aff0, and takes only cores whose other fields are zero and whose Aff0 is below
/// ``Support/CoreIndex/limit``: the fault path finds a core's own stack and flag by that number
/// (`Exceptions/Vectors.S`). Each core the kernel starts is checked here first, and the boot core by
/// ``verifyStartState()``.
extension Machine {
    /// The affinity fields of `MPIDR_EL1`: Aff3 in bits 39:32, Aff2 in 23:16, Aff1 in 15:8 and Aff0
    /// in 7:0 (Arm DDI 0487 M.d, D24.2.128). The rest are flags and RES bits.
    private static let affinityMask: UInt64 = 0xff_00ff_ffff

    /// The first affinity field, Aff0, which numbers the core.
    static let firstAffinityMask: UInt64 = 0xff

    /// The affinity of the core that runs the caller.
    ///
    /// - Context: Any, at EL1. A thread may move to another core at any switch, so the answer
    ///   holds until the caller next blocks or yields.
    public static var coreAffinity: UInt64 {
        arch_core_identity() & affinityMask
    }

    /// The number of the core that runs the caller.
    ///
    /// - Context: Any, at EL1, as ``coreAffinity``.
    public static var coreIndex: CoreIndex {
        guard let index = coreIndex(ofAffinity: coreAffinity) else {
            preconditionFailure("a core the kernel does not number runs it")
        }

        return index
    }

    /// The number of the core of `affinity`, or nil when the kernel does not take that core.
    public static func coreIndex(ofAffinity affinity: UInt64) -> CoreIndex? {
        guard affinity & ~firstAffinityMask == 0 else {
            return nil
        }

        return CoreIndex(rawValue: Int(affinity))
    }

    /// Asks the firmware to start the core of `affinity` in the thread whose context is `context`, a
    /// new thread's that has never run.
    ///
    /// The core begins at `arch_core_start` (`Boot/boot.S`), with translation and caches off, sets
    /// itself up as the boot stub set up the boot core, on the kernel's own tables, and switches
    /// into the thread with interrupts masked: the thread's entry runs first. Before the call every
    /// earlier write of the caller's is made visible to every core, so the new core finds the
    /// thread's stack and anything else written for it. The call returns once the firmware has
    /// accepted the request; the core starts some time after.
    ///
    /// - Context: Thread.
    /// - Important: Throws for a core the kernel does not number, before any call, and for each
    ///   refusal of the firmware's.
    public static func startCore(affinity: UInt64, on context: ThreadContext) throws(CoreStartError) {
        guard coreIndex(ofAffinity: affinity) != nil else {
            throw .outsideCoreLimit
        }

        arch_complete_memory_accesses()
        try PSCI.startCore(affinity: affinity, entry: arch_core_start_address(), contextID: context.word)
    }
}
