/// The two channels belong to one shell life. Only one batch can be in flight.
public enum ShellLimits {
    /// Input or a completion for the operation currently blocking the interpreter.
    public static let inbox = 1

    /// The session drains replies while the interpreter is processing the batch.
    public static let outbox = 16
}

/// A by-value input batch or run of output bytes. No arena storage crosses domains.
public struct ShellBytes: BitwiseCopyable, Sendable {
    private var bytes = InlineArray<64, UInt8>(repeating: 0)
    public private(set) var count = 0

    public init() {}

    public var isFull: Bool { count == bytes.count }

    /// Reject overflow without changing the existing payload.
    public mutating func append(_ byte: UInt8) -> Bool {
        guard !isFull else { return false }
        bytes[count] = byte
        count += 1
        return true
    }

    /// Only initialized bytes are part of the message.
    public subscript(index: Int) -> UInt8 {
        precondition(index >= 0 && index < count)
        return bytes[index]
    }
}

/// A name identifies a request. Only the server endpoint carries permissions.
public enum ShellOperation: BitwiseCopyable, Sendable {
    case summary
    case launch(ShellLaunch)
    case powerOff
}

/// A failed child has already been reported on the session's output stream.
public enum ShellResult: BitwiseCopyable, Sendable {
    case done
    case refused
    case failed

    /// Ctrl+C stopped the child. The user knows.
    case cancelled

    /// No public command has the name.
    case unknown

    /// The session could not read the request, and looked nothing up.
    case invalid
}

public enum ShellInput: BitwiseCopyable, Sendable {
    case bytes(ShellBytes)
    case completion(ShellResult)
}

public enum ShellOutput: BitwiseCopyable, Sendable {
    case ready
    case text(ShellBytes)
    case erase
    case lineBreak
    case request(ShellOperation)
    case prompt
    case batchComplete
}
