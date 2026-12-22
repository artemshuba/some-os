/// What a complete command line asks for.
public enum Command: Equatable {
    /// A command the interpreter answers itself. None takes an operand.
    public enum BuiltIn: Equatable, Sendable {
        case help
        case about
        case shutdown
    }

    /// Nothing but spaces.
    case empty

    case builtIn(BuiltIn)

    /// A built-in command followed by operands, which must not run: `shutdown now` is no shutdown.
    case misused(BuiltIn)

    /// Programs, by the names the session looks up, the output of each joined to the input of the next.
    /// A single command is one stage.
    case programs([CommandWords])

    case rejected(SyntaxProblem)

    /// Reads the line `bytes`, without its terminator. Names match in every byte, case included.
    public static func parse(_ bytes: [UInt8]) -> Command {
        do throws(SyntaxProblem) {
            let stages = try WordSplitter.stages(of: bytes)

            guard stages.count > 1 else {
                return try single(stages[0])
            }

            return .programs(try joined(stages))
        } catch {
            return .rejected(error)
        }
    }

    /// The built-in command called `name`, which no program may be called.
    ///
    /// Compares bytes: comparing strings needs Unicode tables the kernel's image does not have.
    public static func builtIn(named name: [UInt8]) -> BuiltIn? {
        if name.elementsEqual("help".utf8) { return .help }
        if name.elementsEqual("about".utf8) { return .about }
        if name.elementsEqual("shutdown".utf8) { return .shutdown }
        return nil
    }

    /// The command of a line without bars.
    private static func single(_ words: [[UInt8]]) throws(SyntaxProblem) -> Command {
        guard !words.isEmpty else {
            return .empty
        }

        let command = try CommandWords(words)

        guard let builtIn = builtIn(named: command.name) else {
            return .programs([command])
        }

        return command.operands.isEmpty ? .builtIn(builtIn) : .misused(builtIn)
    }

    /// The programs of a line with bars. Each keeps the limits of a single command, and all their words
    /// share the packed size of one launch.
    private static func joined(_ stages: [[[UInt8]]]) throws(SyntaxProblem) -> [CommandWords] {
        var commands: [CommandWords] = []
        var packedByteCount = 0

        for words in stages {
            let command = try CommandWords(words)

            if let builtIn = builtIn(named: command.name) {
                throw .joinedBuiltIn(builtIn)
            }

            packedByteCount += command.packedByteCount
            commands.append(command)
        }

        guard packedByteCount <= CommandLimits.packedByteCount else {
            throw .tooLong
        }

        return commands
    }
}
