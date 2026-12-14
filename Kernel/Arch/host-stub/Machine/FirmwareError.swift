/// The stub of `FirmwareError` (`Kernel/Arch/aarch64/Machine/FirmwareError.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public enum FirmwareError: Error, Equatable {
    case notDescribed
    case unknownConduit

    public var reason: StaticString {
        notHosted()
    }
}
