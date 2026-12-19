import Support

/// The stub of `BoxAddressSpace` (`Kernel/Arch/aarch64/Box/BoxAddressSpace.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public struct BoxAddressSpace: ~Copyable {
    public mutating func load<Content: ByteSource>(
        _ content: Content,
        at address: VirtualAddress,
        pageCount: Int,
        for use: MemoryUse
    ) throws(BoxError) {
        notHosted()
    }

    public func withBytes(
        of range: Range<VirtualAddress>,
        for access: BoxMappings.Access,
        _ body: (Span<UInt8>) -> Void
    ) -> Int? {
        notHosted()
    }

    public func isMapped(_ range: Range<VirtualAddress>, for access: BoxMappings.Access) -> Bool {
        notHosted()
    }

    public func write<Content: ByteSource>(_ content: Content, at address: VirtualAddress) -> Bool {
        notHosted()
    }
}
