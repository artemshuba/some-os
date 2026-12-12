/// Makes a device's registers reachable: whoever owns the kernel's address space.
///
/// Drivers never see a translation table. They pass the mapper they were given to
/// `Device.takeRegisters`, which asks it to map the register block before handing the block out.
/// On the machine the mapper is the kernel's memory; a hosted bottom layer, which has no device
/// registers, refuses every request.
///
/// - Context: Thread context or early boot, one caller at a time. Never interrupt context.
public protocol DeviceMemoryMapper: ~Copyable {
    /// Maps the pages that cover `addresses` as device memory, each at its own address. Mapping
    /// pages that are already mapped as device memory at themselves succeeds and changes nothing.
    ///
    /// - Throws: ``MappingError`` when the pages cannot be mapped; nothing new is reachable then
    ///   that the caller may rely on.
    mutating func mapDeviceMemory(_ addresses: Range<PhysicalAddress>) throws(MappingError)
}
