import Support

/// The stub of `BoxRegisters` (`Kernel/Arch/aarch64/Box/BoxRegisters.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public final class BoxRegisters {
    public init(entry: VirtualAddress, stackTop: VirtualAddress) {
        notHosted()
    }

    public subscript(general index: Int) -> UInt64 {
        get { notHosted() }
        set { notHosted() }
    }
}
