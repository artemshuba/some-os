import Support

/// The stub of `MemoryError` (`Kernel/Arch/aarch64/Memory/MemoryError.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public enum MemoryError: Error, Equatable {
    case ramNotDescribed
    case ramDoesNotHoldTheKernel
    case outsideKernelRegion
    case mapping(MappingError)
    case noRoomForFrameBitmap
    case noFreeThreadStackSlot
    case outOfPageFrames

    public var reason: StaticString {
        notHosted()
    }
}
