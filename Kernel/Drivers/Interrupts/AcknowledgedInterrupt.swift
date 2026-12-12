/// An interrupt the CPU has taken from the interrupt controller and not yet finished with.
///
/// Only the controller makes one, when it is asked which interrupt fired, and completing it
/// consumes it: an interrupt is completed at most once, and only one the controller returned can
/// be completed. Completing one twice is the compile error "consumed more than once".
///
/// - Context: Interrupt. It lives from the acknowledgment to the completion of one interrupt.
public struct AcknowledgedInterrupt: ~Copyable {
    /// Which source fired.
    public let id: InterruptID

    /// What the controller returned when the interrupt was acknowledged, all of it, to be written
    /// back whole when it is completed: Arm recommends writing `GICC_EOIR` with the entire value
    /// read from `GICC_IAR` (Arm IHI 0048B.b, 4.4.5).
    let acknowledgment: UInt32

    /// Makes the record of the interrupt `id`, acknowledged with the register value
    /// `acknowledgment`. Only the controller calls it.
    init(id: InterruptID, acknowledgment: UInt32) {
        self.id = id
        self.acknowledgment = acknowledgment
    }
}
