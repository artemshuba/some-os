import Support

/// The machine's memory as the kernel owns it: its address space, in which drivers map their
/// registers.
///
/// Made once, by ``Machine/adoptMemory(_:ram:)``, and owned by `kernelMain`, which lends it to the
/// drivers it brings up. While translation is off every physical address reaches its device
/// already, so mapping succeeds without writing anything.
///
/// - Context: Thread context or early boot, one caller at a time. Never interrupt context.
public struct KernelMemory: ~Copyable, DeviceMemoryMapper {
    /// The end of the region the kernel maps itself in: the 512 GiB that entry 0 of the level 0
    /// table covers (Arm DDI 0487 M.d, D8.2, Table D8-16). The rest of the lower half is left for
    /// other address spaces.
    static let kernelRegionEnd = PhysicalAddress(1 << 39)

    init() {}

    /// Maps the pages that cover `addresses` as device memory, each at its own address.
    ///
    /// - Throws: ``MappingError/outsideAddressSpace`` when the registers lie at or above 512 GiB,
    ///   outside the kernel's region.
    public mutating func mapDeviceMemory(_ addresses: Range<PhysicalAddress>) throws(MappingError) {
        guard addresses.upperBound <= Self.kernelRegionEnd else {
            throw .outsideAddressSpace
        }
    }
}
