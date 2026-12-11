import Support

/// The console the kernel writes to before it knows what devices the machine has.
///
/// It is the PL011 port at the address QEMU's `virt` machine puts its first serial port at. This is
/// the one device address written into the kernel: every other device will be found in the device
/// tree, and this one will be too once the kernel reads it. QEMU's documentation warns that device
/// locations other than flash and RAM may change between QEMU versions (QEMU 11.1.4
/// docs/system/arm/virt.rst, "Hardware configuration information for bare-metal programming").
///
/// - Context: Early boot, and inside `panic`, whenever that is called.
public enum EarlyConsole {
    /// Where the port's registers start: `base_memmap[VIRT_UART0]` in QEMU 11.1.4 hw/arm/virt.c,
    /// and `reg` of the device tree node `/pl011@9000000` that QEMU 11.1.4 generates.
    private static let baseAddress: UInt64 = 0x0900_0000

    /// The size of the port's register window in bytes: the same two sources as the base address.
    private static let windowByteCount: UInt64 = 0x1000

    /// Opens the console.
    ///
    /// - Context: Early boot. Called once, by `kernelMain`.
    public static func open() -> PL011 {
        makePort()
    }

    /// A second owner of the same port.
    ///
    /// It brings the port up again, so the panic path prints whether or not the console was opened
    /// before.
    ///
    /// - Important: Only for `panic`. It is valid there because `panic` never returns, there is
    ///   one CPU and interrupts are masked, so the first owner never runs again. `panic` itself
    ///   establishes none of the last two: they hold because the kernel runs one CPU with
    ///   interrupts masked throughout. Once interrupts are unmasked, `panic` must mask them before
    ///   it calls this, and once other CPUs run, it must stop them first.
    /// - Context: Inside `panic` only.
    public static func stealForPanic() -> PL011 {
        makePort()
    }

    /// Makes the port's region and hands it to the driver.
    private static func makePort() -> PL011 {
        let base = PhysicalAddress(baseAddress)
        let region = MMIORegion(identityMapped: base..<base.advanced(by: windowByteCount))

        // The window is the kernel's own constant, so a driver that refuses it means the kernel
        // itself is wrong, not the machine.
        do {
            return try PL011(registers: region)
        } catch {
            preconditionFailure("the early console's window is smaller than a PL011's register block")
        }
    }
}
