/// Called by the bottom layer, in thread context, when a tick preempted a typed domain's own code:
/// gives the CPU away, then returns to the preempted code, or ends its job when the domain is being
/// stopped (``OwnCode/yieldPreempted()``).
///
/// The interrupt handler asked for it; the bottom layer returns here from the interrupt instead of
/// to the preempted instruction, and back to that instruction when this returns.
///
/// - Context: Thread, on the preempted domain's thread, with interrupts masked; returns with them
///   masked.
@c(kernelPreempted)
public func kernelPreempted() {
    OwnCode.yieldPreempted()
}
