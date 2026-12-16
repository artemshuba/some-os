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

    #if SELFTEST_DELIBERATE_FAULT
        /// The address the `readUnmapped` fault reads: `0xFFFF_0000_0000_0000`, in the upper half,
        /// whose walks `TCR_EL1.EPD1` disables, so the access is a translation fault at level 0
        /// (Arm DDI 0487 M.d, D24.2.193). Observed: syndrome `0x96000004`.
        private static let upperHalfAddress: UInt64 = 0xffff_0000_0000_0000

        /// The address the `readNull` fault reads: `0x10`, a field of a struct at a null pointer.
        /// Nothing maps the first 2 MiB, so the walk ends at level 2. Observed: syndrome
        /// `0x96000006`.
        private static let nearNullAddress: UInt64 = 0x10
    #endif

    /// Checks that the CPU entered the kernel in a state the kernel supports: at EL1, on a core the
    /// kernel numbers, with the zeroed data cleared, with memory routines that work, and with
    /// translation on and the image mapped as it was linked.
    ///
    /// - Context: Early boot, before anything else is asked of the machine.
    public static func verifyStartState() throws(StartStateError) {
        guard CPU.currentExceptionLevel == supportedExceptionLevel else {
            throw .unsupportedExceptionLevel
        }

        guard coreIndex(ofAffinity: coreAffinity) != nil else {
            throw .bootCoreOutsideLimit
        }

        // The two probes are the first and last words of `.bss` and nothing writes them, so both
        // read zero only if the boot stub cleared the whole range.
        guard arch_zeroed_data_first_probe == 0, arch_zeroed_data_last_probe == 0 else {
            throw .zeroedDataNotCleared
        }

        guard CompilerRuntimeCheck.passes() else {
            throw .compilerRuntimeBroken
        }

        try TranslationAudit.verify()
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

    /// Writes how the kernel's image is mapped, without a line ending: its code, constants and data,
    /// each with the access it allows.
    ///
    /// - Context: Any. Does not allocate.
    public static func writeTranslation<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
        sink.write("code ")
        write(MemoryMap.code, to: &sink)
        sink.write(" read-execute, constants ")
        write(MemoryMap.constants, to: &sink)
        sink.write(" read-only, data ")
        write(MemoryMap.data, to: &sink)
        sink.write(" read-write")
    }

    /// Asks the firmware to power the machine off, and halts if the firmware returns.
    ///
    /// Interrupts are masked first: QEMU takes the power-off as a request and stops the machine a
    /// little later, and a tick taken in between would run kernel code after the last call.
    ///
    /// - Context: Any. Never returns.
    public static func powerOff() -> Never {
        maskInterrupts()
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

    /// Whether this execution context masks IRQs. A masked thread need not be a handler.
    ///
    /// - Context: Any at EL1. Reads the mask without changing it.
    public static var interruptsAreMasked: Bool {
        arch_irqs_masked() != 0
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
    /// - Context: Thread, after the interrupt handler has its devices: first to start taking them, then
    ///   to end a span that masked them.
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

    /// Tells the CPU that the code waits in a spin loop, for another core to change something: a
    /// hint, which changes nothing the code sees. Under QEMU's TCG, which runs every core on one
    /// host thread in turn, it hands the host thread to the next core sooner, so the core the
    /// waiter waits for runs; measured on the stack-starvation boot test, which is slower than its
    /// limit without it.
    ///
    /// - Context: Any.
    public static func pauseWhileSpinning() {
        arch_pause_while_spinning()
    }

    #if SELFTEST_DELIBERATE_FAULT
        /// Takes `fault` on purpose. Only the self-test kernels do this.
        ///
        /// - Context: EL1 with interrupts masked. If the access succeeds, the CPU halts and the
        ///   boot test reports a hang.
        public static func faultOnPurpose(_ fault: DeliberateFault) -> Never {
            switch fault {
            case .readUnmapped:
                _ = arch_selftest_fault(upperHalfAddress)
            case .readNull:
                _ = arch_selftest_fault(nearNullAddress)
            case .writeCode:
                arch_selftest_store()
            case .executeData:
                arch_selftest_execute()
            case .overflowStack:
                arch_selftest_overflow()
            }

            halt()
        }
    #endif

    // MARK: - Device tree and firmware

    /// The memory the platform's loader left the device tree blob in.
    ///
    /// The blob is not checked here: `DeviceTree`'s initializer checks it before anything in it is
    /// trusted.
    ///
    /// - Context: Early boot.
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
