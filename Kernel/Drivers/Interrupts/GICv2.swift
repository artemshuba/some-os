import Support

/// The interrupt controller the kernel uses. On this machine an Arm GICv2.
///
/// The portable kernel names this and not the driver, so a bottom layer with another controller
/// can stand under it unchanged.
public typealias InterruptController = GICv2

/// The Arm Generic Interrupt Controller, architecture version 2: its Distributor, which decides
/// which interrupts are forwarded, and the CPU interfaces of the cores the kernel runs on
/// (Arm IHI 0048B.b, the GIC Architecture Specification, version 2.0).
///
/// Every core reaches its own CPU interface at the same addresses, and its own copy of the
/// Distributor's registers for its private interrupts (`GICD_ISENABLER0`, `GICD_IPRIORITYR0` to
/// `GICD_IPRIORITYR7`): the GIC banks them (4.1.4, "Register banking"; 4.3.5 and 4.3.11). So one
/// `GICv2` serves every core, and each operation but ``init(discoveredIn:mappingInto:)`` acts on
/// the bank of the core that runs it and only borrows the driver: cores may share it.
///
/// The driver holds the controller's register offsets and bits and no address: it claims the
/// controller's device tree node from the inventory and takes the node's two register windows,
/// the Distributor's and the CPU interface's, in the order the GIC's binding gives them (Linux
/// v6.12 `Documentation/devicetree/bindings/interrupt-controller/arm,gic.yaml`, `reg`).
///
/// It enables private peripheral interrupts at one priority, each on the core that asks, and leaves
/// their trigger as the controller fixes it (``enable(_:)``). A shared peripheral interrupt, whose
/// driver is a domain, it routes once, disabled, with its trigger, the same priority and its target
/// CPUs, and then enables and disables on request (`GICv2+SharedLines.swift`).
///
/// Each register has the direction the specification gives it (Table 4-1, Table 4-2): reading
/// `GICC_IAR` acknowledges an interrupt and writing it means nothing, so it is a
/// ``ReadOnlyRegister``; `GICC_EOIR` is the reverse, a ``WriteOnlyRegister``; and a write to
/// `GICD_ISENABLERn` acts only on the bits set in it, so it is written and never read back.
///
/// - Context: Early boot or a core's start for bring-up and enabling; interrupt for acknowledging
///   and completing. Takes no lock: each core's bank is touched only by that core, and its owner
///   serializes the calls of one core.
public struct GICv2: ~Copyable {
    // MARK: - Register values

    /// The Distributor's control register, `GICD_CTLR` (Arm IHI 0048B.b, 4.3.1).
    private struct DistributorControl: OptionSet, RegisterValue {
        /// `EnableGrp0`, bit 0: pending Group 0 interrupts are forwarded to the CPU interfaces
        /// (Arm IHI 0048B.b, 4.3.1, Table 4-5). The driver does not program the groups: typically
        /// every interrupt resets into Group 0, though on a GICv2 without the Security Extensions
        /// that is implementation defined (4.3.4, "GICD_IGROUPR0 reset value"). QEMU's `virt`
        /// machine delivers the timer's interrupt with only Group 0 enabled (observed in the boot
        /// test's exception log).
        static let forwardsGroup0 = DistributorControl(rawValue: 1 << 0)

        let rawValue: UInt32
    }

    /// The CPU interface's control register, `GICC_CTLR` (Arm IHI 0048B.b, 4.4.1).
    private struct InterfaceControl: OptionSet, RegisterValue {
        /// `EnableGrp0`, bit 0: the interface signals Group 0 interrupts to the CPU (Arm IHI
        /// 0048B.b, 4.4.1, Table 4-31). With `FIQEn`, bit 3, clear, as here, they are signaled as
        /// IRQs.
        static let signalsGroup0 = InterfaceControl(rawValue: 1 << 0)

        let rawValue: UInt32
    }

    /// One of the set-enable registers, `GICD_ISENABLERn`: a 1 written to bit `m` enables
    /// interrupt `32n + m`, and a 0 has no effect (Arm IHI 0048B.b, 4.3.5, Table 4-9).
    private struct SetEnableBits: RegisterValue {
        let rawValue: UInt32

        init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        /// The value that enables bit `bit` of the register and leaves every other interrupt as
        /// it is.
        init(bit: UInt32) {
            self.rawValue = 1 << bit
        }
    }

    /// One of the priority registers, `GICD_IPRIORITYRn`: a priority byte for each of four
    /// interrupts, byte offset 0 in bits 7:0 (Arm IHI 0048B.b, 4.3.11, Table 4-15).
    private struct Priorities: RegisterValue {
        /// The width of one priority field in bits.
        private static let fieldBitWidth: UInt32 = 8

        /// The bits of one priority field, at byte offset 0.
        private static let fieldMask: UInt32 = 0xff

        let rawValue: UInt32

        /// The same priorities, with the field at `byteOffset` set to `priority`.
        func setting(_ priority: UInt32, atByteOffset byteOffset: UInt32) -> Priorities {
            let shift = byteOffset * Self.fieldBitWidth
            let others = rawValue & ~(Self.fieldMask << shift)
            return Priorities(rawValue: others | (priority & Self.fieldMask) << shift)
        }
    }

    /// The priority mask register, `GICC_PMR`: only an interrupt whose priority value is below it
    /// is signaled to the CPU (Arm IHI 0048B.b, 4.4.2, Table 4-32).
    private struct PriorityMask: RegisterValue {
        /// The mask that lets every priority through: 0xFF, the lowest priority there is. A GIC
        /// with fewer than 256 levels ignores the low bits it lacks, so this is its lowest mask too
        /// (Arm IHI 0048B.b, 4.4.2, Table 4-32).
        static let lowest = PriorityMask(rawValue: 0xff)

        let rawValue: UInt32
    }

    /// What reading the interrupt acknowledge register, `GICC_IAR`, returns: the ID of the
    /// interrupt it acknowledged in bits 9:0, and for a software-generated interrupt the CPU that
    /// raised it in bits 12:10 (Arm IHI 0048B.b, 4.4.4, Table 4-34).
    private struct Acknowledgment: RegisterValue {
        /// The bits of the interrupt ID, bits 9:0.
        private static let interruptIDMask: UInt32 = 0x3ff

        let rawValue: UInt32

        /// The ID of the acknowledged interrupt, or of a special number when none was.
        var interruptID: UInt32 {
            rawValue & Self.interruptIDMask
        }
    }

    /// What is written to the end of interrupt register, `GICC_EOIR`: the whole value read from
    /// `GICC_IAR` for the interrupt being ended (Arm IHI 0048B.b, 4.4.5, Table 4-36).
    private struct EndOfInterrupt: RegisterValue {
        let rawValue: UInt32
    }

    // MARK: - Interrupt numbers

    /// The ID of private peripheral interrupt number 0: IDs 16 to 31 are private peripheral
    /// interrupts (Arm IHI 0048B.b, 2.2.1). ``Device`` turns an entry of `interrupts` into an ID
    /// with it.
    static let firstPrivatePeripheralID: UInt32 = 16

    /// The ID of shared peripheral interrupt number 0: IDs 32 to 1019 are shared peripheral
    /// interrupts, and the IDs below are private to a CPU (Arm IHI 0048B.b, 2.2.1).
    static let firstSharedPeripheralID: UInt32 = 32

    /// How many interrupts one `GICD_ISENABLERn` covers, one per bit, as `GICD_ICENABLERn` and
    /// `GICD_ICPENDRn` do (Arm IHI 0048B.b, 4.3.5, 4.3.6 and 4.3.8).
    static let enableBitsPerRegister: UInt32 = 32

    /// The offset of `GICD_ISENABLER0`; register `n` is `4n` bytes further (Arm IHI 0048B.b,
    /// Table 4-1 and 4.3.5).
    static let setEnableOffset: UInt64 = 0x100

    // MARK: - Device tree

    /// The `compatible` name of the controller's device tree node: the GIC of the Cortex-A15, the
    /// GICv2 the binding lists (Linux v6.12
    /// `Documentation/devicetree/bindings/interrupt-controller/arm,gic.yaml`, `compatible`).
    /// QEMU's `virt` machine with `gic-version=2` gives its `intc@8000000` node this name (observed
    /// in `Tests/SupportTests/DeviceTree/Fixtures/qemu-virt.dtb`).
    private static let deviceTreeName: StaticString = "arm,cortex-a15-gic"

    /// The entry of the node's `reg` that holds the Distributor's registers: the first region
    /// (Linux v6.12 `arm,gic.yaml`, `reg`).
    private static let distributorEntry = 0

    /// The entry of the node's `reg` that holds the CPU interface's registers: the second region
    /// (Linux v6.12 `arm,gic.yaml`, `reg`).
    private static let interfaceEntry = 1

    // MARK: - Register layout

    /// The size of every register in bytes, and of the access the driver makes to each: all GIC
    /// registers are 32 bits wide (Arm IHI 0048B.b, 4.1.3), and all support 32-bit word accesses
    /// (4.1.4).
    private static let registerByteCount: UInt64 = 4

    /// The offset of `GICD_CTLR` in the Distributor's window (Arm IHI 0048B.b, Table 4-1).
    private static let distributorControlOffset: UInt64 = 0x000

    /// The offset of `GICD_IPRIORITYR0`; register `n` is `4n` bytes further (Arm IHI 0048B.b,
    /// Table 4-1 and 4.3.11).
    private static let prioritiesOffset: UInt64 = 0x400

    /// How much of the Distributor's window the driver needs, in bytes: the register map runs to
    /// `0xFFC` (Arm IHI 0048B.b, Table 4-1).
    private static let distributorByteCount: UInt64 = 0x1000

    /// The offset of `GICC_CTLR` in the CPU interface's window (Arm IHI 0048B.b, Table 4-2).
    private static let interfaceControlOffset: UInt64 = 0x000

    /// The offset of `GICC_PMR` (Arm IHI 0048B.b, Table 4-2).
    private static let priorityMaskOffset: UInt64 = 0x004

    /// The offset of `GICC_IAR` (Arm IHI 0048B.b, Table 4-2).
    private static let acknowledgeOffset: UInt64 = 0x00c

    /// The offset of `GICC_EOIR` (Arm IHI 0048B.b, Table 4-2).
    private static let endOfInterruptOffset: UInt64 = 0x010

    /// How much of the CPU interface's window the driver needs, in bytes: the registers it uses end
    /// at `0x014`, and the window holds at least the interface's first page of registers up to
    /// `0x0FC` (Arm IHI 0048B.b, Table 4-2).
    private static let interfaceByteCount: UInt64 = 0x100

    /// How many interrupts one `GICD_IPRIORITYRn` covers, one per byte (Arm IHI 0048B.b, 4.3.11).
    private static let prioritiesPerRegister: UInt32 = 4

    // MARK: - Special interrupt numbers

    /// The first of the IDs reserved for special purposes, 1020 to 1023: `GICC_IAR` returns one of
    /// them when no interrupt was acknowledged, 1023 when none is pending with enough priority
    /// (Arm IHI 0048B.b, 3.2.5 and 4.4.4).
    private static let firstSpecialID: UInt32 = 1020

    // MARK: - Tuning

    /// The priority every enabled interrupt gets: the middle of the range, so it is below
    /// ``PriorityMask/lowest`` and signaled, with room for later sources above and below it. Its
    /// low four bits are clear, so it reads back the same on a GIC with as few as 16 levels, the
    /// least the architecture allows (Arm IHI 0048B.b, 4.3.11).
    private static let interruptPriority: UInt32 = 0xa0

    // MARK: - State

    /// The Distributor's registers, owned for the life of the driver. Internal for the signals
    /// between cores (`GICv2+Signals.swift`).
    let distributor: MMIORegion

    /// The CPU interface's registers, owned for the life of the driver.
    private let interface: MMIORegion

    // MARK: - Bring-up

    /// Claims the controller from the inventory and turns it on: the Distributor forwards and the
    /// calling core's CPU interface signals, with no priority masked (``prepareThisCore()``). It enables no interrupt itself; each is
    /// enabled by ``enable(_:)``.
    ///
    /// - Throws: ``DiscoveryError`` when the tree has no controller this driver can drive, which
    ///   is the answer on a machine with another version of the GIC, or
    ///   ``DiscoveryError/registers(_:)`` when a window is smaller than the driver needs. Nothing
    ///   was written then.
    /// - Important: Which interrupts are enabled at reset is implementation defined (Arm IHI
    ///   0048B.b, Table 4-1, `GICD_ISENABLERn`). Direct boot assumes QEMU's reset state.
    ///   EFI clears inherited private peripheral and shared lines before enabling the timer.
    /// - Context: Early boot, with interrupts masked.
    public init<Source: ByteSource, Mapper: DeviceMemoryMapper & ~Copyable>(
        discoveredIn inventory: inout DeviceInventory<Source>,
        mappingInto memory: inout Mapper
    ) throws(DiscoveryError) {
        var device = try inventory.claim(compatibleWith: Self.deviceTreeName)
        let distributor = try device.takeRegisters(Self.distributorEntry, mappingInto: &memory)
        let interface = try device.takeRegisters(Self.interfaceEntry, mappingInto: &memory)

        do {
            try self.init(distributor: distributor, interface: interface)
        } catch {
            throw .registers(error)
        }
    }

    /// Takes the two windows and turns the controller on, after checking that each is large
    /// enough.
    ///
    /// The priority mask is opened before anything is forwarded, so the first interrupt enabled
    /// is signaled as soon as it is pending.
    private init(distributor: consuming MMIORegion, interface: consuming MMIORegion) throws(MMIOError) {
        guard distributor.byteCount >= Self.distributorByteCount else {
            throw .regionTooSmall(requiredByteCount: Self.distributorByteCount, actualByteCount: distributor.byteCount)
        }
        guard interface.byteCount >= Self.interfaceByteCount else {
            throw .regionTooSmall(requiredByteCount: Self.interfaceByteCount, actualByteCount: interface.byteCount)
        }

        self.distributor = distributor
        self.interface = interface

        #if EFI_KERNEL
            clearFirmwareLines()
        #endif
        self.interface.register(at: Self.priorityMaskOffset).store(PriorityMask.lowest)
        self.distributor.register(at: Self.distributorControlOffset).store(DistributorControl.forwardsGroup0)
        self.interface.register(at: Self.interfaceControlOffset).store(InterfaceControl.signalsGroup0)
    }

    /// Turns the calling core's CPU interface on, as bring-up turned on the boot core's: it
    /// signals, with no priority masked. The Distributor is on already.
    ///
    /// The priority mask is opened first, as in bring-up. Both registers are the core's own copy
    /// (Arm IHI 0048B.b, 4.1.4).
    ///
    /// - Context: A core's start, with interrupts masked.
    public borrowing func prepareThisCore() {
        interface.register(at: Self.priorityMaskOffset).store(PriorityMask.lowest)
        interface.register(at: Self.interfaceControlOffset).store(InterfaceControl.signalsGroup0)
    }

    // MARK: - Lines

    /// Has the controller deliver `line` to the calling core: gives it the kernel's one priority,
    /// then enables it.
    ///
    /// The priority is written first, so the interrupt is never forwarded at its reset priority.
    /// A private line's priority and enable bit are the core's own (Arm IHI 0048B.b, 4.3.5 and
    /// 4.3.11), so each core enables it for itself.
    ///
    /// - Throws: ``DiscoveryError/unsupportedInterruptSpecifier`` for a shared peripheral interrupt
    ///   (an ID of 32 or more), before anything is written. Such a line is routed with
    ///   ``configureShared(_:targets:)`` and enabled with ``enableShared(_:)``. The line's ID comes
    ///   from the device tree, so this is refused and not trapped on.
    /// - Context: Early boot or a core's start, with interrupts masked.
    public borrowing func enable(_ line: borrowing InterruptLine) throws(DiscoveryError) {
        let id = line.id.rawValue
        guard id < Self.firstSharedPeripheralID else {
            throw .unsupportedInterruptSpecifier
        }

        enablePrivate(id)
    }

    /// Gives the calling core's private interrupt `id`, below 32, the kernel's one priority, then
    /// enables it: the priority first, so the interrupt is never forwarded at its reset priority.
    /// Its priority and enable bit are the core's own (Arm IHI 0048B.b, 4.3.5 and 4.3.11).
    ///
    /// - Context: Early boot or a core's start, with interrupts masked.
    borrowing func enablePrivate(_ id: UInt32) {
        setPriority(of: id)
        setEnabled(id)
    }

    /// Gives interrupt `id` the kernel's one priority. The priority register is read and written
    /// back, so the other three interrupts it holds keep theirs; for a private interrupt it is the
    /// calling core's own copy (Arm IHI 0048B.b, 4.3.11).
    ///
    /// - Context: Early boot, a core's start, or thread context for a shared interrupt that is
    ///   disabled, under the kernel lock, which serializes the read and the write.
    borrowing func setPriority(of id: UInt32) {
        let priorities: Register<Priorities> = distributor.register(
            at: Self.distributorOffset(
                of: id, from: Self.prioritiesOffset, fieldsPerRegister: Self.prioritiesPerRegister)
        )
        let byteOffset = id % Self.prioritiesPerRegister
        priorities.store(priorities.load().setting(Self.interruptPriority, atByteOffset: byteOffset))
    }

    /// Enables interrupt `id` at the Distributor: one write of its bit alone to `GICD_ISENABLERn`,
    /// whose zeroes leave every other interrupt as it is (Arm IHI 0048B.b, 4.3.5).
    ///
    /// - Context: Any: one register write.
    borrowing func setEnabled(_ id: UInt32) {
        let setEnable: WriteOnlyRegister<SetEnableBits> = distributor.writeOnlyRegister(
            at: Self.distributorOffset(
                of: id, from: Self.setEnableOffset, fieldsPerRegister: Self.enableBitsPerRegister)
        )
        setEnable.store(SetEnableBits(bit: id % Self.enableBitsPerRegister))
    }

    /// The offset of the register that holds interrupt `id`'s field, in the Distributor's bank of
    /// registers that starts at `bankOffset` with `fieldsPerRegister` fields each: register
    /// `id / fieldsPerRegister`, 4 bytes apart (Arm IHI 0048B.b, 4.3).
    static func distributorOffset(of id: UInt32, from bankOffset: UInt64, fieldsPerRegister: UInt32) -> UInt64 {
        bankOffset + UInt64(id / fieldsPerRegister) * registerByteCount
    }

    // MARK: - Serving interrupts

    /// Takes the highest-priority interrupt pending for the calling core, or nil when none is
    /// pending any more.
    ///
    /// Reading `GICC_IAR` is the acknowledgment: from then on the interrupt is active, and it must
    /// be completed. Nil comes with one of the special IDs, which need no completion (Arm IHI
    /// 0048B.b, 4.4.5). That happens when the interrupt the CPU was signaled for was withdrawn
    /// before this read.
    ///
    /// - Context: Interrupt.
    public borrowing func acknowledge() -> AcknowledgedInterrupt? {
        let acknowledgeRegister: ReadOnlyRegister<Acknowledgment> = interface.readOnlyRegister(
            at: Self.acknowledgeOffset
        )
        let acknowledgment = acknowledgeRegister.load()
        guard acknowledgment.interruptID < Self.firstSpecialID else {
            return nil
        }

        return AcknowledgedInterrupt(
            id: InterruptID(acknowledgment.interruptID), acknowledgment: acknowledgment.rawValue)
    }

    /// Tells the controller the interrupt has been served, by writing back to `GICC_EOIR` the
    /// value its acknowledgment read (Arm IHI 0048B.b, 4.4.5).
    ///
    /// The interrupt is consumed, so it cannot be completed again.
    ///
    /// - Context: Interrupt.
    public borrowing func complete(_ interrupt: consuming AcknowledgedInterrupt) {
        let endOfInterrupt: WriteOnlyRegister<EndOfInterrupt> = interface.writeOnlyRegister(
            at: Self.endOfInterruptOffset
        )
        endOfInterrupt.store(EndOfInterrupt(rawValue: interrupt.acknowledgment))
    }
}
