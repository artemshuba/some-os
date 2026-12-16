import Support

/// What the kernel assumes about QEMU's `virt` machine before it has read the device tree.
///
/// Everything else about the machine is read from the device tree. This file and the board's part
/// of the linker script, `memory-map.ld` beside it, are the whole of what the kernel believes about
/// the board without asking: to move the kernel to another AArch64 board, this directory is what
/// changes.
///
/// What QEMU's loader guarantees when it starts a bare-metal ELF image on this machine, and
/// `boot.S` relies on:
///
/// - the CPU is in AArch64 state at EL1, because `virt` defaults to `secure=off` and
///   `virtualization=off`, so the CPU has neither EL3 nor EL2 (QEMU 11.1.4
///   docs/system/arm/virt.rst, "Machine-specific options"; `Machine.verifyStartState` checks it);
/// - the MMU is off and the image is loaded at its link addresses;
/// - no data cache holds a line that differs from memory, so the tables `boot.S` writes with the
///   caches off are what the CPU reads once they are on (Arm DDI 0487 M.d, D7.5.6, makes this the
///   loader's duty; QEMU models no cache, so it holds);
/// - the PC is at the ELF entry point, `_start`;
/// - the general-purpose registers carry nothing: `x0` is zero, not a pointer to the device tree
///   (observed with QEMU 11.1.4), which QEMU writes at the start of RAM instead (`memory-map.ld`).
///
/// In the disk profile the EFI application establishes the same CPU state and copies the tree
/// to the same address. It also leaves a handoff page and the final memory map in the window.
/// The kernel consumes no input registers in either profile.
public enum Platform {
    /// How the kernel reaches the firmware: the instruction that carries a call to it.
    public enum FirmwareConduit: UInt8, Sendable {
        /// `HVC`: the firmware interface is served from EL2, or by the emulator.
        case hypervisorCall = 1

        /// `SMC`: the firmware interface is served from EL3.
        case secureMonitorCall = 2
    }

    /// The registers of the port the kernel prints on before it has read the device tree: a
    /// PL011, `base_memmap[VIRT_UART0]` in QEMU 11.1.4 hw/arm/virt.c.
    ///
    /// A place, not a right: making a register window here still needs code inside `Drivers`.
    public static var earlyConsoleRegisters: Range<PhysicalAddress> {
        let base = PhysicalAddress(earlyConsoleBase)
        return base..<base.advanced(by: earlyConsoleByteCount)
    }

    /// The conduit of the firmware's power-off call before the device tree has named it: HVC. The
    /// installed QEMU's device tree says `method = "hvc"` in its `/psci` node, and QEMU 11.1.4
    /// hw/arm/virt.c, `machvirt_init`, picks HVC when virtualization is off.
    public static let earlyFirmwareConduit = FirmwareConduit.hypervisorCall

    /// Where the registers of the port the kernel prints on before the device tree start:
    /// `base_memmap[VIRT_UART0]` in QEMU 11.1.4 hw/arm/virt.c, and `reg` of the node
    /// `/pl011@9000000` in the device tree the installed QEMU 11.1.4 generates. QEMU's
    /// documentation warns that device locations other than flash and RAM may change between
    /// versions (QEMU 11.1.4 docs/system/arm/virt.rst, "Hardware configuration information for
    /// bare-metal programming").
    private static let earlyConsoleBase: UInt64 = 0x0900_0000

    /// The size of that register window in bytes: the same two sources.
    private static let earlyConsoleByteCount: UInt64 = 0x1000
}
