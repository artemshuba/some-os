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

    /// A program, by the name the session looks up.
    case program(CommandWords)

    case rejected(SyntaxProblem)

    /// Reads the line `bytes`, without its terminator. Names match in every byte, case included.
    public static func parse(_ bytes: [UInt8]) -> Command {
        do throws(SyntaxProblem) {
            let words = try WordSplitter.words(of: bytes)

            guard !words.isEmpty else {
                return .empty
            }

            let command = try CommandWords(words)

            guard let builtIn = builtIn(named: command.name) else {
                return .program(command)
            }

            return command.operands.isEmpty ? .builtIn(builtIn) : .misused(builtIn)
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
}
