/// The stub of `StartStateError` (`Kernel/Arch/aarch64/Machine/StartStateError.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public enum StartStateError: Error, Equatable {
    case unsupportedExceptionLevel
    case bootCoreOutsideLimit
    case zeroedDataNotCleared
    case compilerRuntimeBroken
    case translationOff
    case cachesOff
    case writableMemoryCanExecute
    case unexpectedTranslationControl
    case unexpectedTableBase
    case imageProtectionWrong

    public var reason: StaticString {
        notHosted()
    }
}
