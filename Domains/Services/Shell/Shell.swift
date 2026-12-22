import ShellSession
import ShellSyntax
import someOS

/// The interpreter can exchange messages only with the session that started it.
public struct ShellGrant: ~Copyable, Sendable {
    let input: Receiver<ShellInput>
    let output: Sender<ShellOutput>

    public init(input: consuming Receiver<ShellInput>, output: consuming Sender<ShellOutput>) {
        self.input = input
        self.output = output
    }
}

/// Keep edits, command recognition and pending input in the current domain's arena.
public enum Shell: DomainProgram {
    public static let name: StaticString = "shell"

    public static func run(_ grant: borrowing ShellGrant) async {
        var line = ConsoleLine()
        do throws(ChannelError) {
            try await grant.output.send(.ready)
            try await grant.write("Type help for commands.\n")
            try await grant.output.send(.prompt)
            try await grant.output.send(.batchComplete)
            while case .bytes(let batch) = try await grant.input.receive() {
                guard try await process(batch, line: &line, grant: grant) else { return }
            }
        } catch {
            // Closing the endpoint discards the rest of the batch and the partial line.
            return
        }
    }

    /// A shutdown or a closed peer discards the suffix without sending a boundary.
    static func process(_ batch: ShellBytes, line: inout ConsoleLine, grant: borrowing ShellGrant)
        async throws(ChannelError) -> Bool
    {
        var echo = ShellBytes()
        for index in 0..<batch.count {
            let byte = batch[index]
            let edit = line.receive(byte)
            if case .ignore = edit { continue }
            if case .echo = edit {
                // Each input byte contributes at most one byte to this run.
                guard echo.append(byte) else { return false }
                continue
            }
            if echo.count > 0 {
                try await grant.output.send(.text(echo))
                echo = ShellBytes()
            }
            switch edit {
            case .erase:
                try await grant.output.send(.erase)
                continue
            case .tooLong:
                try await grant.output.send(.lineBreak)
                try await grant.write("Command too long.\n")
            case .invalid:
                try await grant.output.send(.lineBreak)
                try await grant.write("Invalid character in command.\n")
            case .interrupt:
                try await grant.write("^C\n")
            case .submit(let bytes):
                try await grant.output.send(.lineBreak)
                guard try await grant.execute(Command.parse(bytes)) else { return false }
            case .ignore, .echo: break
            }
            try await grant.output.send(.prompt)
        }
        if echo.count > 0 { try await grant.output.send(.text(echo)) }
        try await grant.output.send(.batchComplete)
        return true
    }
}

/// Where `help` puts what a command does.
private enum HelpLayout {
    /// The columns a name takes with the spaces after it.
    static let nameColumn = 10

    /// The spaces after a name too long for its column.
    static let smallestGap = 2
}

extension ShellGrant {
    /// Wait for exactly one result before examining the rest of the paste.
    fileprivate func execute(_ command: Command) async throws(ChannelError) -> Bool {
        let operation: ShellOperation
        var stages: [CommandWords] = []

        switch command {
        case .empty: return true
        case .rejected(let problem):
            try await write(problem.message)
            return true
        case .misused(let builtIn):
            try await write(builtIn.usage)
            return true
        case .builtIn(.help): return try await writeHelp()
        case .builtIn(.about): operation = .summary
        case .builtIn(.shutdown): operation = .powerOff
        case .programs(let commands):
            stages = commands
            operation = .launch(ShellLaunch(commands))
        }

        try await output.send(.request(operation))
        let result: ShellResult

        switch try await input.receive() {
        case .completion(let reply):
            result = reply
        case .stageRefusal(let reply, let stage):
            // A single command's refusal reads as it always did. Of several, it names the one it is about.
            if stages.count > 1, stages.indices.contains(stage) {
                try await write(stages[stage].name + Array(": ".utf8))
            }
            result = reply
        default:
            return false
        }

        switch result {
        case .refused: try await write("Permission denied.\n")
        case .unknown: try await write("Unknown command. Type help for commands.\n")
        case .invalid: try await write("Invalid command.\n")
        case .unavailable: try await write("This system does not carry the command.\n")
        case .takesNoInput: try await write("Takes no input from a bar.\n")
        case .done:
            if case .powerOff = operation { return false }
        // The session has said how the program ended.
        case .noThread, .notStarted, .exited, .faulted, .cancelled: break
        }

        return true
    }

    /// Lists the interpreter's own commands and, between them, those of the session's catalog, which it
    /// asks for one at a time. Returns false when the session answers something else.
    private func writeHelp() async throws(ChannelError) -> Bool {
        try await writeCommand(Array("help".utf8), Array("List commands".utf8))
        try await writeCommand(Array("about".utf8), Array("Show system information".utf8))

        // The data disk may add any number of them. The session says where they end.
        var position = 0

        while true {
            try await output.send(.request(.catalogEntry(position)))

            guard case .catalogEntry(let entry) = try await input.receive() else { return false }
            guard let entry else { break }

            try await writeCommand(entry.name, entry.description + Array(entry.origin.mark.utf8))
            position += 1
        }

        try await writeCommand(Array("shutdown".utf8), Array("Power off".utf8))
        return true
    }

    /// One line of `help`: the name in its column, then what the command does.
    private func writeCommand(_ name: [UInt8], _ description: [UInt8]) async throws(ChannelError) {
        let gap = max(HelpLayout.smallestGap, HelpLayout.nameColumn - name.count)
        try await write(name + Array(repeating: UInt8(ascii: " "), count: gap) + description + [10])
    }

    fileprivate func write(_ text: String) async throws(ChannelError) {
        try await write(Array(text.utf8))
    }

    /// Split long replies into the same bounded values as echo.
    private func write(_ text: [UInt8]) async throws(ChannelError) {
        var run = ShellBytes()
        for byte in text {
            if run.isFull {
                try await output.send(.text(run))
                run = ShellBytes()
            }
            guard run.append(byte) else { return }
        }
        if run.count > 0 { try await output.send(.text(run)) }
    }
}

extension ShellCatalogEntry.Origin {
    /// What `help` says after the description.
    fileprivate var mark: String {
        switch self {
        case .shipped: ""
        case .installed: " (installed)"
        case .hidden: " (installed, hidden)"
        }
    }
}

extension Command.BuiltIn {
    /// What the user types for the command.
    fileprivate var name: String {
        switch self {
        case .help: "help"
        case .about: "about"
        case .shutdown: "shutdown"
        }
    }

    /// What the user reads instead of the command's effect when it was given operands.
    fileprivate var usage: String {
        "usage: \(name)\n"
    }
}

extension SyntaxProblem {
    fileprivate var message: String {
        switch self {
        case .unmatchedQuote: "Missing closing quote.\n"
        case .danglingEscape: "Nothing follows the last backslash.\n"
        case .unsupportedEscape: "A backslash escapes only a double quote or a backslash.\n"
        case .invalidByte: "Invalid character in command.\n"
        case .invalidName: "Invalid command name.\n"
        case .tooManyOperands: "Too many operands.\n"
        case .tooLong: "Command too long.\n"
        case .missingStage: "Missing command next to a bar.\n"
        case .tooManyStages: "Too many commands.\n"
        case .joinedBuiltIn(let builtIn): "\(builtIn.name) cannot be joined with a bar.\n"
        }
    }
}
