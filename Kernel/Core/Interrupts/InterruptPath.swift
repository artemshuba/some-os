/// Called by the bottom layer each time the CPU takes an interrupt.
///
/// The bottom layer saves every register of the interrupted code before the call and restores them
/// after it returns. Nothing unmasks interrupts yet, so nothing calls this; it exists so that the
/// vector table links.
///
/// - Context: Interrupt, with interrupts masked, on the interrupted code's stack. Returns.
@c(kernelInterrupt)
public func kernelInterrupt() {}
