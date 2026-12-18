import Arch
import Drivers
import Support

/// The boot's proof that a box's floating-point control, flags and thread word stay the box's: the
/// CPU has one FPCR, FPSR and TPIDR_EL0, which the box sets at EL0 and the kernel uses too.
///
/// The box (`Tests/Guest/Programs/Scheduling/fpstate.c`) sets all three to values the kernel never
/// uses and checks, round after round, that its calls and the ticks that take the CPU from it leave
/// them as it set them.
/// Meanwhile its parent wakes between the box's runs and checks that the kernel's own values never
/// changed, and once more after the box ended.
///
/// - Context: Thread, after `Scheduler.start()`.
enum SharedRegisterDemonstration {
    /// The start of the parent's line about the kernel's registers.
    ///
    /// Part of the boot-test interface: the boot test requires `BOX_SHARED_REGISTERS_LINE` in the
    /// Makefile.
    private static let lineStart: StaticString = "box fpstate: "

    /// The FPSR flags the box sets and nothing in the kernel does: the saturation flag (QC, bit 27)
    /// and the invalid-operation flag (IOC, bit 0), as `Tests/Guest/Programs/Scheduling/fpstate.c`
    /// names them. The kernel's own arithmetic may set the other flags, so only these two are compared.
    private static let boxStatusFlags: UInt64 = 0x800_0001

    /// How many times the parent wakes while the box runs, and how many ticks it sleeps before each.
    private static let checkCount = 4
    private static let ticksBetweenChecks: UInt64 = 2

    /// Runs the box, checks the kernel's registers while it runs and after, and writes the lines.
    static func run(writingTo console: inout Console) {
        let kernelRegisters = SharedRegisters.current
        let channel = ConsoleChannel(name: "fpstate")
        let box = HardwareDomain.start("fpstate", running: .fpstate, handing: [.console(channel)])
        var kept = true

        for _ in 0..<checkCount {
            Scheduler.sleep(ticks: ticksBetweenChecks)
            kept = kept && isKernels(SharedRegisters.current, comparedWith: kernelRegisters)
        }

        channel.drain(into: &console, lineStart: DomainDemonstration.lineStart)
        DomainDemonstration.writeEnding(of: box, to: &console)
        kept = kept && isKernels(SharedRegisters.current, comparedWith: kernelRegisters)

        console.writeDiagnostic(lineStart)

        if kept && box.interruptionCount > 0 {
            console.write("the kernel kept its own floating-point control, flags and thread word\n")
        } else if kept {
            console.write("was never interrupted, so the kernel's registers were not tested\n")
        } else {
            console.write("the kernel's floating-point control, flags or thread word changed\n")
        }
    }

    /// Whether `registers` are the kernel's: the control and the thread word as they were, and none
    /// of the box's flags in the status that the kernel did not have.
    private static func isKernels(_ registers: SharedRegisters, comparedWith kernel: SharedRegisters) -> Bool {
        registers.floatingPointControl == kernel.floatingPointControl && registers.threadWord == kernel.threadWord
            && registers.floatingPointStatus & boxStatusFlags == kernel.floatingPointStatus & boxStatusFlags
    }
}
