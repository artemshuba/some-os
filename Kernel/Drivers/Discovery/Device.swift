import Support

/// One device claimed from the inventory: the right to take its registers, each entry once.
///
/// Only ``DeviceInventory/claim(compatibleWith:)`` makes one, and only for a node nobody claimed
/// before. The device hands out its parts by index, because the binding of each kind of device
/// says what entry 0 and entry 1 of its `reg` are, and it remembers which entries it has handed
/// out, so taking one twice is refused.
///
/// This file and `EarlyConsole.swift` are the only places that turn an address into an
/// ``MMIORegion``; here the address comes from the node's `reg`, read after the claim. Taking the
/// registers is internal to `Drivers`: code above it can claim a device, but only a driver can
/// turn it into a register window, so only a driver can touch registers.
///
/// - Context: Early boot.
public struct Device<Source: ByteSource>: ~Copyable {
    /// How many entries of `reg` a device tracks: one per bit of ``takenRegisters``.
    private static var registerEntryCapacity: Int { UInt32.bitWidth }

    /// The alignment, in bytes, a register window must start on: that of the 32-bit registers
    /// ``MMIORegion`` hands out, which trap on an unaligned address.
    private static var registerAlignment: UInt64 { UInt64(MemoryLayout<UInt32>.size) }

    /// The node the device was claimed as.
    private let node: DeviceTree<Source>.Node

    /// The early console's registers if it still had an owner when the device was claimed: no
    /// window over them is handed out.
    private let reservedForEarlyConsole: Range<PhysicalAddress>?

    /// One bit per entry of `reg`, set once the entry was taken.
    private var takenRegisters: UInt32 = 0

    /// Makes the device for a node the inventory has just marked claimed.
    init(node: DeviceTree<Source>.Node, reservedForEarlyConsole: Range<PhysicalAddress>?) {
        self.node = node
        self.reservedForEarlyConsole = reservedForEarlyConsole
    }

    /// Takes entry `index` of the device's `reg` as a register window.
    ///
    /// The entry is read with the parent's cell counts, in the parent's address space, which for a
    /// child of the root is the physical bus. With the MMU off, that is also where the CPU reaches
    /// it.
    ///
    /// - Throws: ``DiscoveryError/missingResource`` when there is no such entry, it does not fit 64
    ///   bits, or `index` is beyond what a device tracks; ``DiscoveryError/alreadyTaken`` when it was
    ///   taken before; ``DiscoveryError/malformedRegisters`` when it is misaligned, empty or runs
    ///   past the end of the address space; ``DiscoveryError/reservedForEarlyConsole`` when it
    ///   overlaps the early console's registers while those still have an owner. The entry is not
    ///   marked taken then.
    /// - Important: Internal to `Drivers`, so that the portable kernel never holds a register
    ///   window: it hands the inventory to a driver's initializer, which takes the registers.
    /// - Context: Early boot.
    mutating func takeRegisters(_ index: Int) throws(DiscoveryError) -> MMIORegion {
        guard index >= 0, index < Self.registerEntryCapacity, let block = node.registerBlock(index) else {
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

        takenRegisters |= bit
        return MMIORegion(identityMapped: addresses)
    }
}
