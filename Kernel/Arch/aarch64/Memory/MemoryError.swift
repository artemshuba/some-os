import Support

/// Why the kernel cannot adopt the machine's memory, or map a device's registers into it.
///
/// Thrown by ``Machine/adoptMemory(_:ram:)`` and ``KernelMemory/mapDeviceMemory(_:)``. The caller
/// stops with ``reason``: without its memory the kernel cannot go on.
public enum MemoryError: Error, Equatable {
    /// The device tree has no usable memory node, so the kernel does not know where RAM is.
    case ramNotDescribed

    /// The RAM the device tree describes does not hold the kernel image or the device tree's own
    /// window, so the tree and the linked kernel disagree about the machine.
    case ramDoesNotHoldTheKernel

    /// RAM or a device lies at or above 512 GiB, outside the region the kernel maps itself in.
    case outsideKernelRegion

    /// A mapping the adoption needed failed.
    case mapping(MappingError)

    /// No free stretch of RAM is large enough for the bitmap that tracks the page frames.
    case noRoomForFrameBitmap

    /// The violated expectation, in words for a panic message.
    public var reason: StaticString {
        switch self {
        case .ramNotDescribed: "the device tree describes no memory"
        case .ramDoesNotHoldTheKernel: "the memory the device tree describes does not hold the kernel"
        case .outsideKernelRegion: "memory lies outside the kernel's region"
        case .mapping(let error): error.reason
        case .noRoomForFrameBitmap: "no free memory is large enough for the page frame bitmap"
        }
    }
}
