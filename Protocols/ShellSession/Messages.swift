/// The two channels belong to one shell life. Only one batch can be in flight.
public enum ShellLimits {
    /// Input or a completion for the operation currently blocking the interpreter.
    public static let inbox = 1

    /// The session drains replies while the interpreter is processing the batch.
    public static let outbox = 16

    /// How many commands a session's catalog may list.
    public static let catalogEntryCount = 16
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

    /// The command at this position of the session's catalog, for `help`. The answer is a
    /// ``ShellInput/catalogEntry(_:)``, not a completion.
    case catalogEntry(Int)
    case launch(ShellLaunch)
    case powerOff
}

/// What came of a request.
///
/// Each has one owner of its message. The interpreter words the refusals, for which nothing was
/// allocated. Of a program it was told started, or tried to, the session has said on its output whatever
/// the user must know, and the interpreter gets the kind of ending without the kernel's reasons. Of
/// several joined programs it gets the ending of the last one that failed.
public enum ShellResult: BitwiseCopyable, Equatable, Sendable {
    /// An operation that runs no program took effect.
    case done

    // MARK: Refusals

    /// The session could not read the request, and looked nothing up.
    case invalid

    /// No public command has the name.
    case unknown

    /// This session has no right to the operation, or is busy with another.
    case refused

    /// The command is granted, and the system's image does not carry its program.
    case unavailable

    /// The command follows a bar, and its program is given no input to read.
    case takesNoInput

    // MARK: Endings

    /// The kernel had no thread for the program, which never ran. It may have one later. Of several, none
    /// ran: the others were stopped before they could.
    case noThread

    /// The program could not be loaded, and never ran.
    case notStarted

    /// The program ended by itself with this status.
    case exited(status: Int64)

    /// The program was stopped for what it did.
    case faulted

    /// Ctrl+C stopped the program, or the end of the session did.
    case cancelled
}

public enum ShellInput: BitwiseCopyable, Sendable {
    case bytes(ShellBytes)
    case completion(ShellResult)

    /// A launch refused for the command at `stage`, from 0, which nothing was allocated for. None of its
    /// commands runs.
    case stageRefusal(ShellResult, stage: Int)

    /// The command the interpreter asked for, or nil past the end of the catalog.
    case catalogEntry(ShellCatalogEntry?)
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
