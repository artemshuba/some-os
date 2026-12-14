import Support

/// The stub of `ThreadStack` (`Kernel/Arch/aarch64/Threads/ThreadStack.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public struct ThreadStack: ~Copyable {
    public let addresses: Range<VirtualAddress>
}
