import ArchAssembly

/// The Power State Coordination Interface: the firmware's calls that switch CPUs and the whole
/// machine on and off.
///
/// The calls go through HVC, the conduit QEMU's `virt` machine uses when the guest starts at EL1
/// with no EL2: the installed QEMU's device tree says `method = "hvc"` in its `/psci` node, and
/// QEMU 11.1.4 hw/arm/virt.c, `machvirt_init`, picks HVC when virtualization is off. The device tree
/// describes the conduit, but the call is needed before and while the device tree is read, because
/// the kernel's panic path powers the machine off.
enum PSCI {
    /// The identifier of `SYSTEM_OFF`, PSCI 0.2 function 8 in the 32-bit fast-call range that starts
    /// at `0x8400_0000`. Zero-extended into x0. Source: QEMU 11.1.4 target/arm/kvm-consts.h,
    /// `QEMU_PSCI_0_2_FN_SYSTEM_OFF`, agreeing with Linux include/uapi/linux/psci.h,
    /// `PSCI_0_2_FN_SYSTEM_OFF`. PSCI (Arm DEN 0022) not opened.
    private static let systemOffFunctionID: UInt64 = 0x8400_0008

    /// The value of an argument `SYSTEM_OFF` does not take.
    private static let unusedArgument: UInt64 = 0

    /// Asks the firmware to power the machine off.
    ///
    /// On QEMU the call does not return: QEMU requests its own shutdown and the process exits with
    /// status 0 (QEMU 11.1.4 target/arm/tcg/psci.c, `arm_handle_psci_call`).
    ///
    /// - Context: Any, at EL1.
    /// - Important: Returns when the firmware refuses or no firmware answers the call; the caller
    ///   decides what to do then.
    static func systemOff() {
        _ = arch_hvc(systemOffFunctionID, unusedArgument, unusedArgument, unusedArgument)
    }
}
