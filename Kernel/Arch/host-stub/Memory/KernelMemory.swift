import Support

/// The stub of `KernelMemory` (`Kernel/Arch/aarch64/Memory/KernelMemory.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public struct KernelMemory: ~Copyable, DeviceMemoryMapper {
    public var pageCount: Int {
        notHosted()
    }

    public var freePageCount: Int {
        notHosted()
    }

    public var threadStacksInUse: Int {
        notHosted()
    }

    public var boxIdentifiersInUse: Int {
        notHosted()
    }

    public mutating func mapDeviceMemory(_ addresses: Range<PhysicalAddress>) throws(MappingError) {
        notHosted()
    }

    public mutating func takePages(_ count: Int) throws(PageFrameError) -> PageFrameRun {
        notHosted()
    }

    public mutating func returnPages(_ run: consuming PageFrameRun) {
        notHosted()
    }

    public mutating func makeThreadStack() throws(MemoryError) -> ThreadStack {
        notHosted()
    }

    public mutating func returnThreadStack(_ stack: consuming ThreadStack) {
        notHosted()
    }

    public mutating func makeBoxAddressSpace(pageCount: Int) throws(BoxError) -> BoxAddressSpace {
        notHosted()
    }

    public mutating func endBoxAddressSpace(_ space: consuming BoxAddressSpace) {
        notHosted()
    }

    public func memory(of run: borrowing PageFrameRun) -> UnsafeMutableRawBufferPointer {
        notHosted()
    }
}
