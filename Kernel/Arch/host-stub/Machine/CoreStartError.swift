/// The stub of `CoreStartError` (`Kernel/Arch/aarch64/Machine/CoreStartError.swift`): its public
/// interface, which runs nothing. The check of the hosted seam builds against it; see that file for
/// what each member means.
public enum CoreStartError: Error, Equatable {
    case outsideCoreLimit
    case noFirmware
    case invalidParameters
    case invalidAddress
    case alreadyOn
    case onPending
    case internalFailure
    case denied
    case unexpectedResult

    public var reason: StaticString {
        notHosted()
    }
}
