import ArchAssembly
import Platform

/// The Power State Coordination Interface: the firmware's calls that switch CPUs and the whole
/// machine on and off.
///
/// The calls go through the conduit the platform names, `Platform.earlyFirmwareConduit`. The device
/// tree describes the conduit too, but the call is needed before and while the device tree is
/// read, because the kernel's panic path powers the machine off.
enum PSCI {
    /// The identifier of `SYSTEM_OFF`: `0x8400_0008`, a 32-bit function identifier, zero-extended
    /// into x0 (Arm DEN 0022 F.b, 5.1.9). The call does not return (5.1.9, 5.10).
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
        switch Platform.earlyFirmwareConduit {
        case .hypervisorCall:
            _ = arch_hvc(systemOffFunctionID, unusedArgument, unusedArgument, unusedArgument)
        case .secureMonitorCall:
            // The kernel has no routine for a secure monitor call: a platform that names that
            // conduit gets no call, and the caller decides what to do, as when the firmware refuses.
            return
        }
    }
}
