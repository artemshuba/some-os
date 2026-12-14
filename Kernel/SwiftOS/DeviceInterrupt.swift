/// The right to one device's interrupt line: to wait for its next interrupt.
///
/// A capability: only the kernel makes one, over a line it claimed from the device tree at boot,
/// and it cannot be copied; it may be sent, which moves it. Dropping it closes it: the line is
/// disabled and goes back to the kernel.
///
/// The line is disabled except while a task waits in ``next()``. When it interrupts, the kernel
/// disables it again, and the waiting task wakes; the device is then the driver's to serve, with
/// no interrupt from it until the next ``next()``. A level-triggered device that still holds its
/// interrupt then interrupts at once, as it should.
public struct DeviceInterrupt: ~Copyable, Transferable {
    /// The kernel's slot this capability names.
    package let slot: SlotName

    /// The capability for `slot`. Only the kernel makes one.
    package init(slot: SlotName) {
        self.slot = slot
    }

    deinit {
        KernelLink.services.close(slot)
    }

    /// An interrupt line carries its own capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { interrupt, visit in visit(interrupt.slot) }
    }

    /// Enables the line and waits until it interrupts.
    ///
    /// It returns once the line has interrupted since it was enabled here, which may be an
    /// interrupt the device raised just before, for a cause the driver has already served: a
    /// driver reads its device's state after each wake, as every driver must.
    ///
    /// - Throws: ``DeviceError/closed`` when the domain does not hold the line any more,
    ///   ``DeviceError/cancelled`` when the task was cancelled while it waited. The line stays
    ///   enabled then, and an interrupt that comes meanwhile ends the next call at once.
    public func next() async throws(DeviceError) {
        let services = KernelLink.services

        guard services.armInterrupt(slot) else {
            throw .closed
        }

        while true {
            switch services.takeInterrupt(slot) {
            case .fired:
                return

            case .closed:
                throw .closed

            case .waiting:
                do {
                    try await ChannelWait.suspend(.interrupt, on: slot)
                } catch {
                    throw .cancelled
                }
            }
        }
    }
}
