import Support

/// The stub of `MappedBytes` (`Kernel/Arch/aarch64/Memory/MappedBytes.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public struct MappedBytes: ByteSource {
    public let addresses: Range<PhysicalAddress>

    public var byteCount: Int {
        notHosted()
    }

    public init(addresses: Range<PhysicalAddress>) {
        notHosted()
    }

    public func byte(at offset: Int) -> UInt8 {
        notHosted()
    }
}
