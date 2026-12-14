/// The stub of `SharedRegisters` (`Kernel/Arch/aarch64/Box/SharedRegisters.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public struct SharedRegisters: Equatable {
    public static var current: SharedRegisters {
        notHosted()
    }

    public let floatingPointControl: UInt64
    public let floatingPointStatus: UInt64
    public let threadWord: UInt64
}
