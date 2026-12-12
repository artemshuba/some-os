/// Why the kernel cannot use the firmware the device tree describes.
///
/// Thrown by ``Machine/adoptFirmware(describedBy:)``. Nothing was changed: later firmware calls,
/// the power-off among them, still go through the conduit the platform assumes. The caller stops
/// with ``reason``.
public enum FirmwareError: Error, Equatable {
    /// No child of the root is a PSCI 0.2 or 1.0 node, so the tree does not say how to reach the
    /// firmware's power calls (Linux v6.12 `Documentation/devicetree/bindings/arm/psci.yaml`).
    case notDescribed

    /// The PSCI node's `method` is missing, or is neither "hvc" nor "smc", the two conduits its
    /// binding allows (Linux v6.12 `Documentation/devicetree/bindings/arm/psci.yaml`, `method`).
    case unknownConduit

    /// The violated expectation, in words for a panic message.
    public var reason: StaticString {
        switch self {
        case .notDescribed:
            "the device tree describes no firmware power interface"
        case .unknownConduit:
            "the device tree names a firmware conduit that is neither hvc nor smc"
        }
    }
}
