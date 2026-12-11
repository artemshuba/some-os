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

    /// Checks that the CPU entered the kernel in a state the kernel supports.
    ///
    /// - Context: Early boot, before anything else is asked of the machine.
    public static func verifyStartState() throws(StartStateError) {
        guard CPU.currentExceptionLevel == supportedExceptionLevel else {
            throw .unsupportedExceptionLevel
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

    /// Writes a stretch of memory as two full-width hexadecimal addresses, "0x…..<0x…".
    private static func write<Sink: ByteSink & ~Copyable>(_ range: Range<PhysicalAddress>, to sink: inout Sink) {
        sink.write(hex: range.lowerBound.rawValue)
        sink.write("..<")
        sink.write(hex: range.upperBound.rawValue)
    }
}
