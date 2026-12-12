import ArchAssembly
import Support

/// The machine the kernel runs on, as the portable kernel sees it.
///
/// This is the whole of what `Core` asks of the CPU layer: it names no register, exception level or
/// linker address. Whatever the kernel says about the machine, this type writes.
public enum Machine {
    /// The exception level the kernel is written for. A CPU with neither EL2 nor EL3, as QEMU's
    /// `virt` machine has by default, resets into EL1 (QEMU 11.1.4 target/arm/cpu.c,
    /// `arm_cpu_reset_hold`, which resets into the highest level the CPU has). The kernel does not
    /// yet know how to step down from a higher level.
    private static let supportedExceptionLevel = ExceptionLevel.el1

    #if SELFTEST_FAULT
        /// The address the kernel built to fault on purpose reads: `0xFFFF_0000_0000_0000`, above
        /// the physical address size of every AArch64 CPU, which is at most 56 bits
        /// (`ID_AA64MMFR0_EL1.PARange`, Arm DDI 0487 M.d, D24.2.87). With the MMU off an address is
        /// used as it is, and one beyond the physical address size gives an address size fault
        /// (Arm DDI 0487 M.d, D8.2.12.1, R_PPDBS; QEMU 11.1.4 target/arm/ptw.c,
        /// `get_phys_addr_disabled`). Observed: syndrome `0x96000000`, a data abort whose fault
        /// status is an address size fault at level 0.
        private static let deliberateFaultAddress: UInt64 = 0xffff_0000_0000_0000
    #endif

    /// Checks that the CPU entered the kernel in a state the kernel supports: at EL1, with the
    /// zeroed data cleared, and with memory routines that work.
    ///
    /// - Context: Early boot, before anything else is asked of the machine.
    public static func verifyStartState() throws(StartStateError) {
        guard CPU.currentExceptionLevel == supportedExceptionLevel else {
            throw .unsupportedExceptionLevel
        }

        // The two probes are the first and last words of `.bss` and nothing writes them, so both
        // read zero only if the boot stub cleared the whole range.
        guard arch_zeroed_data_first_probe == 0, arch_zeroed_data_last_probe == 0 else {
            throw .zeroedDataNotCleared
        }

        guard CompilerRuntimeCheck.passes() else {
            throw .compilerRuntimeBroken
        }
    }

    /// Writes a one-line description of the machine, without a line ending: the architecture, the
    /// exception level, and where the kernel image and the boot stack lie.
    ///
    /// - Context: Any. Does not allocate.
    public static func writeDescription<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
        sink.write("aarch64 at EL")
        sink.write(decimal: CPU.currentExceptionLevel.rawValue)
        sink.write(", kernel image ")
        write(MemoryMap.kernelImage, to: &sink)
        sink.write(", boot stack ")
        write(MemoryMap.bootStack, to: &sink)
    }

    /// Asks the firmware to power the machine off, and halts if the firmware returns.
    ///
    /// - Context: Any. Never returns.
    public static func powerOff() -> Never {
        PSCI.systemOff()
        halt()
    }

    /// Stops this CPU for good: masks every interrupt and waits.
    ///
    /// - Context: Any. Never returns.
    public static func halt() -> Never {
        arch_halt()
    }

    // MARK: - Faults and interrupts

    /// The fault the CPU has just taken through `vector`, read from its exception registers.
    ///
    /// `vector` is the index of the vector table entry that was taken, as the bottom layer passes
    /// it to `kernelFault`.
    ///
    /// - Context: Only inside `kernelFault`, before anything else can take an exception.
    public static func fault(vector: UInt64) -> Fault {
        Fault(vector: vector)
    }

    /// Masks every interrupt class on this CPU. Masking twice is harmless.
    ///
    /// - Context: Any.
    public static func maskInterrupts() {
        arch_mask_interrupts()
    }

    /// Lets this CPU take interrupts. FIQs, SErrors and debug exceptions stay masked.
    ///
    /// An interrupt that is already pending is taken at once, so the handler must have its devices
    /// before this is called.
    ///
    /// - Context: Thread, once, after the interrupt handler has its devices.
    public static func unmaskInterrupts() {
        arch_unmask_interrupts()
    }

    /// Waits until an interrupt is pending. May return early; the caller checks why it woke.
    ///
    /// A pending interrupt ends the wait even while interrupts are masked, and is then not taken.
    ///
    /// - Context: Thread.
    public static func waitForInterrupt() {
        arch_wait_for_interrupt()
    }

    #if SELFTEST_FAULT
        /// Sets SP to an unmapped address and reads a byte there to test the fault stack.
        /// Only the kernel built with `-DSELFTEST_FAULT` does this.
        ///
        /// - Context: EL1 with interrupts masked. If the read succeeds, the CPU halts and the
        ///   boot test reports a hang.
        public static func faultOnPurpose() -> Never {
            _ = arch_selftest_fault(deliberateFaultAddress)
            halt()
        }
    #endif

    // MARK: - Device tree and firmware

    /// The memory the platform's loader left the device tree blob in.
    ///
    /// The blob is not checked here: `DeviceTree`'s initializer checks it before anything in it is
    /// trusted.
    ///
    /// - Context: Early boot, while the MMU is off.
    public static func deviceTreeBlob() -> DeviceTreeBlob {
        DeviceTreeBlob()
    }

    /// Takes the firmware's conduit from the device tree, so later firmware calls, the power-off
    /// among them, use it.
    ///
    /// Until this succeeds they use the conduit the platform assumes. The tree's `/psci` node names
    /// a single HVC or SMC method on an enabled node.
    ///
    /// Catch `FirmwareError` separately from the tree initializer's `DeviceTreeError`. A shared
    /// catch erases both error types and requires `swift_allocError` on Embedded Swift 6.4.3.
    ///
    /// - Context: Early boot, with interrupts masked.
    /// - Important: Throws without changing the conduit when the tree describes no PSCI firmware or
    ///   names a conduit the kernel does not know.
    public static func adoptFirmware<Source: ByteSource>(
        describedBy tree: DeviceTree<Source>
    ) throws(FirmwareError) {
        try PSCI.adoptConduit(describedBy: tree)
    }

    // MARK: - Formatting

    /// Writes a stretch of memory as two full-width hexadecimal addresses, "0x…..<0x…".
    private static func write<Sink: ByteSink & ~Copyable>(_ range: Range<PhysicalAddress>, to sink: inout Sink) {
        sink.write(hex: range.lowerBound.rawValue)
        sink.write("..<")
        sink.write(hex: range.upperBound.rawValue)
    }
}
