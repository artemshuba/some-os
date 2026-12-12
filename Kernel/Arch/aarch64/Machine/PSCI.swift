import ArchAssembly
import Platform
import Support
import Synchronization

/// The conduit firmware calls go through, as a ``Platform/FirmwareConduit`` raw value: the
/// platform's assumption until ``PSCI/adoptConduit(describedBy:)`` stores the one the device tree
/// names.
///
/// An `Atomic` because that is Swift 6's safe way to hold a mutable global, with no `unsafe`. It is
/// used through `load` and `store` only, which compile to plain loads and stores: until the MMU is
/// on the kernel executes no exclusive access (`make test-no-exclusives`). Only `kernelMain` stores,
/// once, in early boot, before interrupts are first unmasked; `panic` may load at any time, and a
/// one-byte load sees the value from before the store or from after it, never a mix.
private let conduitRawValue = Atomic<UInt8>(Platform.earlyFirmwareConduit.rawValue)

/// The Power State Coordination Interface: the firmware's calls that switch CPUs and the whole
/// machine on and off.
///
/// The calls go through the conduit the platform names, `Platform.earlyFirmwareConduit`, until the
/// device tree has named one. The power-off call is needed before and while the device tree is
/// read, because the kernel's panic path powers the machine off.
enum PSCI {
    /// The identifier of `SYSTEM_OFF`: `0x8400_0008`, a 32-bit function identifier, zero-extended
    /// into x0 (Arm DEN 0022 F.b, 5.1.9). The call does not return (5.1.9, 5.10).
    private static let systemOffFunctionID: UInt64 = 0x8400_0008

    /// The value of an argument `SYSTEM_OFF` does not take.
    private static let unusedArgument: UInt64 = 0

    /// The `compatible` names of a PSCI node whose firmware implements PSCI 1.0 or 0.2 (Linux v6.12
    /// `Documentation/devicetree/bindings/arm/psci.yaml`, `compatible`). The kernel needs 0.2 or
    /// later, the first with `SYSTEM_OFF` at a fixed identifier (Arm DEN 0022 F.b, 5.1.9); a node
    /// that says only "arm,psci" describes earlier firmware and does not match.
    private static let compatibleNames: (StaticString, StaticString) = ("arm,psci-1.0", "arm,psci-0.2")

    /// The property of a PSCI node that names its conduit (Linux v6.12
    /// `Documentation/devicetree/bindings/arm/psci.yaml`, `method`).
    private static let methodProperty: StaticString = "method"

    /// The value of `method` that names HVC, and the one that names SMC (same binding, `method`).
    private static let methodNames: (hypervisorCall: StaticString, secureMonitorCall: StaticString) = ("hvc", "smc")

    /// Asks the firmware to power the machine off.
    ///
    /// On QEMU the call does not return: QEMU requests its own shutdown and the process exits with
    /// status 0 (QEMU 11.1.4 target/arm/tcg/psci.c, `arm_handle_psci_call`).
    ///
    /// - Context: Any, at EL1.
    /// - Important: Returns when the firmware refuses or no firmware answers the call; the caller
    ///   decides what to do then.
    static func systemOff() {
        // Only this file stores the conduit, and only a case's raw value. Anything else would be a
        // broken store; it gets no call, and the caller halts as when the firmware refuses.
        guard let conduit = Platform.FirmwareConduit(rawValue: conduitRawValue.load(ordering: .relaxed)) else {
            return
        }

        switch conduit {
        case .hypervisorCall:
            _ = arch_hvc(systemOffFunctionID, unusedArgument, unusedArgument, unusedArgument)
        case .secureMonitorCall:
            _ = arch_smc(systemOffFunctionID, unusedArgument, unusedArgument, unusedArgument)
        }
    }

    /// Makes later calls go through the conduit `tree` names: the `method` of the first child of
    /// the root that is a PSCI 1.0 or 0.2 node.
    ///
    /// - Context: Early boot, with interrupts masked.
    /// - Important: Throws without changing the conduit when the tree describes none the kernel
    ///   can use.
    static func adoptConduit<Source: ByteSource>(describedBy tree: DeviceTree<Source>) throws(FirmwareError) {
        guard let node = psciNode(in: tree) else {
            throw .notDescribed
        }

        let conduit = try conduit(namedBy: node)
        conduitRawValue.store(conduit.rawValue, ordering: .relaxed)
    }

    /// The first child of the root that is compatible with PSCI 1.0 or 0.2, or nil when there is
    /// none.
    private static func psciNode<Source: ByteSource>(in tree: DeviceTree<Source>) -> DeviceTree<Source>.Node? {
        var children = tree.root.children
        while let node = children.next() {
            if node.isCompatible(with: compatibleNames.0) || node.isCompatible(with: compatibleNames.1) {
                return node
            }
        }

        return nil
    }

    /// The conduit `node`'s `method` names.
    private static func conduit<Source: ByteSource>(
        namedBy node: DeviceTree<Source>.Node
    ) throws(FirmwareError) -> Platform.FirmwareConduit {
        guard let method = node.property(methodProperty) else {
            throw .unknownConduit
        }

        if method.containsString(methodNames.hypervisorCall) {
            return .hypervisorCall
        }

        if method.containsString(methodNames.secureMonitorCall) {
            return .secureMonitorCall
        }

        throw .unknownConduit
    }
}
