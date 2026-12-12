import Support

/// The machine's memory as the kernel owns it: its address space, in which drivers map their
/// registers.
///
/// Made once, by ``Machine/adoptMemory(_:ram:)``, and owned by `kernelMain`, which lends it to the
/// drivers it brings up. Holding it is the right to add mappings to the kernel's live tables.
///
/// - Context: Thread context or early boot, one caller at a time. Never interrupt context.
public struct KernelMemory: ~Copyable, DeviceMemoryMapper {
    /// The end of the region the kernel maps itself in.
    static var kernelRegionEnd: PhysicalAddress { LiveTranslation.kernelRegionEnd }

    init() {}

    /// Maps the pages that cover `addresses` as device memory, each at its own address, and makes the
    /// mapping visible before it returns. Pages already mapped as device memory stay as they are,
    /// so two devices in one page share it.
    ///
    /// - Throws: ``MappingError/outsideAddressSpace`` when the registers reach above 512 GiB, outside
    ///   the kernel's region; ``MappingError/alreadyMapped(_:)`` when a page is mapped as something
    ///   else, such as the kernel's own memory; ``MappingError/outOfTableFrames`` when the boot
    ///   pool is used up.
    public mutating func mapDeviceMemory(_ addresses: Range<PhysicalAddress>) throws(MappingError) {
        try LiveTranslation.mapAtItself(addresses, for: .device)
    }
}
