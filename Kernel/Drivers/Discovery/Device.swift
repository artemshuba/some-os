import Support

/// One device claimed from the inventory: the right to take its registers and its interrupts, each
/// entry once.
///
/// Only ``DeviceInventory/claim(compatibleWith:)`` makes one, and only for a node nobody claimed
/// before. The device hands out its parts by index, because the binding of each kind of device
/// says what entry 0 and entry 1 of its `reg` and its `interrupts` are, and it remembers which
/// entries it has handed out, so taking one twice is refused.
///
/// This file and `EarlyConsole.swift` are the only places that turn an address into an
/// ``MMIORegion``, and this file is the only one that turns a number into an ``InterruptLine``;
/// both come from the node, read after the claim. The device, claiming it and everything it hands
/// out are internal to `Drivers`: the portable kernel gives the inventory to a driver's initializer
/// and never holds a device, a register window or the means to take one.
///
/// - Context: Early boot.
struct Device<Source: ByteSource>: ~Copyable {
    // MARK: - Limits

    /// How many entries of `reg`, and of `interrupts`, a device tracks: one per bit of
    /// ``takenRegisters`` and of ``takenInterrupts``.
    private static var entryCapacity: Int { UInt32.bitWidth }

    /// The alignment, in bytes, a register window must start on: that of the 32-bit registers
    /// ``MMIORegion`` hands out, which trap on an unaligned address.
    private static var registerAlignment: UInt64 { UInt64(MemoryLayout<UInt32>.size) }

    // MARK: - Interrupt specifiers

    /// The name of the list of interrupt specifiers of the interrupts the device generates, whose
    /// format the interrupt controller's binding defines (DTSpec v0.4, section 2.4.1).
    private static var interruptsName: StaticString { "interrupts" }

    /// How many cells one entry of `interrupts` holds: type, number and flags, as the binding of
    /// the Arm GIC, the only interrupt controller the kernel drives, gives them (Linux v6.12
    /// `Documentation/devicetree/bindings/interrupt-controller/arm,gic.yaml`, `#interrupt-cells`).
    /// The node's interrupt parent is not looked up: every device is taken to be wired to the GIC.
    private static var interruptSpecifierCells: Int { 3 }

    /// The first cell's value for a shared peripheral interrupt (Linux v6.12 `arm,gic.yaml`,
    /// `#interrupt-cells`).
    private static var sharedPeripheralType: UInt32 { 0 }

    /// The first cell's value for a private peripheral interrupt (Linux v6.12 `arm,gic.yaml`,
    /// `#interrupt-cells`).
    private static var privatePeripheralType: UInt32 { 1 }

    /// The highest number a shared peripheral interrupt's second cell may hold: they are numbered
    /// 0 to 987 (Linux v6.12 `arm,gic.yaml`, `#interrupt-cells`).
    private static var lastSharedPeripheralNumber: UInt32 { 987 }

    /// How many private peripheral interrupts there are: they are numbered 0 to 15 (Linux v6.12
    /// `arm,gic.yaml`, `#interrupt-cells`).
    private static var privatePeripheralCount: UInt32 { 16 }

    /// The bits of the third cell that give the trigger, bits 3:0 (Linux v6.12 `arm,gic.yaml`,
    /// `#interrupt-cells`). A private interrupt's bits 15:8 name CPUs, and are not read.
    private static var triggerFlagsMask: UInt32 { 0xf }

    /// The trigger bits of a rising edge (Linux v6.12 `arm,gic.yaml`, `#interrupt-cells`).
    private static var risingEdgeFlags: UInt32 { 1 }

    /// The trigger bits of an active-high level (Linux v6.12 `arm,gic.yaml`, `#interrupt-cells`).
    /// The falling edge (2) and the active-low level (8) are invalid for a shared interrupt, and
    /// QEMU's `virt` machine gives neither, so the kernel takes only these two.
    private static var levelHighFlags: UInt32 { 4 }

    // MARK: - State

    /// The node the device was claimed as.
    private let node: DeviceTree<Source>.Node

    /// The early console's registers if it still had an owner when the device was claimed: no
    /// window over them is handed out.
    private let reservedForEarlyConsole: Range<PhysicalAddress>?

    /// One bit per entry of `reg`, set once the entry was taken.
    private var takenRegisters: UInt32 = 0

    /// One bit per entry of `interrupts`, set once the entry was taken.
    private var takenInterrupts: UInt32 = 0

    // MARK: - Initialization

    /// Makes the device for a node the inventory has just marked claimed.
    init(node: DeviceTree<Source>.Node, reservedForEarlyConsole: Range<PhysicalAddress>?) {
        self.node = node
        self.reservedForEarlyConsole = reservedForEarlyConsole
    }

    // MARK: - Parts

    /// Takes entry `index` of the device's `reg` as a register window, after `mapper` has mapped
    /// it.
    ///
    /// The entry is read with the parent's cell counts, in the parent's address space, which for a
    /// child of the root is the physical bus. `mapper` maps those addresses at themselves as device
    /// memory before the window exists, so no register window is ever unmapped.
    ///
    /// - Throws: ``DiscoveryError/missingResource`` when there is no such entry, it does not fit 64
    ///   bits, or `index` is beyond what a device tracks; ``DiscoveryError/alreadyTaken`` when it was
    ///   taken before; ``DiscoveryError/malformedRegisters`` when it is misaligned, empty or runs
    ///   past the end of the address space; ``DiscoveryError/reservedForEarlyConsole`` when it
    ///   overlaps the early console's registers while those still have an owner;
    ///   ``DiscoveryError/cannotMap(_:)`` when `mapper` refuses the pages. The entry is not marked
    ///   taken then.
    /// - Context: Early boot.
    mutating func takeRegisters<Mapper: DeviceMemoryMapper & ~Copyable>(
        _ index: Int,
        mappingInto mapper: inout Mapper
    ) throws(DiscoveryError) -> MMIORegion {
        guard index >= 0, index < Self.entryCapacity, let block = node.registerBlock(index) else {
            throw .missingResource
        }

        let bit = UInt32(1) << UInt32(index)
        guard takenRegisters & bit == 0 else {
            throw .alreadyTaken
        }

        let (end, overflowed) = block.start.addingReportingOverflow(block.byteCount)
        guard block.byteCount > 0, block.start % Self.registerAlignment == 0, !overflowed else {
            throw .malformedRegisters
        }

        let addresses = PhysicalAddress(block.start)..<PhysicalAddress(end)
        if let reservedForEarlyConsole, reservedForEarlyConsole.overlaps(addresses) {
            throw .reservedForEarlyConsole
        }

        do {
            try mapper.mapDeviceMemory(addresses)
        } catch {
            throw .cannotMap(error)
        }

        takenRegisters |= bit
        return MMIORegion(identityMapped: addresses)
    }

    /// Takes entry `index` of the device's `interrupts` as an interrupt line.
    ///
    /// The entry is three cells, read as the GIC's binding gives them: a private peripheral
    /// interrupt (type 1) numbered below 16 is ID `16 + number`, a shared one (type 0) numbered up
    /// to 987 is ID `32 + number` (Arm IHI 0048B.b, 2.2.1); the flags cell gives the trigger.
    ///
    /// - Throws: ``DiscoveryError/missingResource`` when the node has no `interrupts`, or more than
    ///   one, or no whole entry `index`, or `index` is beyond what a device tracks;
    ///   ``DiscoveryError/alreadyTaken`` when it was taken before;
    ///   ``DiscoveryError/unsupportedInterruptSpecifier`` when its type is neither of the two, its
    ///   number is out of that type's range, or its trigger is neither a rising edge nor an
    ///   active-high level. The entry is not marked taken then.
    /// - Context: Early boot.
    mutating func takeInterrupt(_ index: Int) throws(DiscoveryError) -> InterruptLine {
        guard index >= 0, index < Self.entryCapacity, let interrupts = node.property(Self.interruptsName) else {
            throw .missingResource
        }

        let bit = UInt32(1) << UInt32(index)
        guard takenInterrupts & bit == 0 else {
            throw .alreadyTaken
        }

        let firstCell = index * Self.interruptSpecifierCells
        guard
            let type = interrupts.cell(firstCell),
            let number = interrupts.cell(firstCell + 1),
            let flags = interrupts.cell(firstCell + 2)
        else {
            throw .missingResource
        }

        let id = try Self.interruptID(type: type, number: number)
        let trigger = try Self.trigger(flags: flags)
        takenInterrupts |= bit
        return InterruptLine(id: id, trigger: trigger)
    }

    /// The trigger the flags cell of an entry of `interrupts` gives.
    ///
    /// - Throws: ``DiscoveryError/unsupportedInterruptSpecifier`` for a trigger other than a rising
    ///   edge or an active-high level.
    private static func trigger(flags: UInt32) throws(DiscoveryError) -> InterruptTrigger {
        switch flags & triggerFlagsMask {
        case risingEdgeFlags: .edge
        case levelHighFlags: .level
        default: throw .unsupportedInterruptSpecifier
        }
    }

    /// The GIC's ID of the interrupt an entry of `interrupts` names by `type` and `number`.
    ///
    /// - Throws: ``DiscoveryError/unsupportedInterruptSpecifier`` for a type other than shared or
    ///   private peripheral, or a number beyond that type's range.
    private static func interruptID(type: UInt32, number: UInt32) throws(DiscoveryError) -> InterruptID {
        switch type {
        case sharedPeripheralType where number <= lastSharedPeripheralNumber:
            InterruptID(GICv2.firstSharedPeripheralID + number)
        case privatePeripheralType where number < privatePeripheralCount:
            InterruptID(GICv2.firstPrivatePeripheralID + number)
        default:
            throw .unsupportedInterruptSpecifier
        }
    }
}
