/// How a source signals its interrupt, as the third cell of its `interrupts` entry says (Linux v6.12
/// `Documentation/devicetree/bindings/interrupt-controller/arm,gic.yaml`, `#interrupt-cells`).
public enum InterruptTrigger: Equatable, Sendable {
    /// Active-high level-sensitive: the source holds the interrupt asserted until its cause is
    /// cleared at the device, so the interrupt is taken again for as long as it is enabled.
    case level

    /// Rising edge: each assertion is one interrupt, pending until it is taken.
    case edge
}
