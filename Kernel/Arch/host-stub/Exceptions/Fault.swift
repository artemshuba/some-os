import Support

/// The stub of `Fault` (`Kernel/Arch/aarch64/Exceptions/Fault.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public struct Fault {
    public let isFromOwnCode: Bool

    public var reason: StaticString {
        notHosted()
    }

    public var isRunTimeCheckFailure: Bool {
        notHosted()
    }

    public var isThreadStackOverflow: Bool {
        notHosted()
    }

    public var instructionAddress: UInt64 {
        notHosted()
    }

    public var accessAddress: UInt64? {
        notHosted()
    }

    public func writeDetails<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
        notHosted()
    }
}
