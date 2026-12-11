/// Why the machine cannot run the kernel as it was started.
public enum StartStateError: Error, Equatable {
    /// The CPU entered the kernel at an exception level other than EL1. Nothing can be done about it
    /// at run time; the caller stops the kernel.
    case unsupportedExceptionLevel

    /// The violated expectation, in words for a panic message.
    public var reason: StaticString {
        switch self {
        case .unsupportedExceptionLevel:
            "the kernel must start at EL1"
        }
    }
}
