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

extension ShellGrant {
    /// Wait for exactly one result before examining the rest of the paste.
    fileprivate func execute(_ command: Command) async throws(ChannelError) -> Bool {
        let operation: ShellOperation
        switch command {
        case .empty: return true
        case .rejected(let problem):
            try await write(problem.message)
            return true
        case .misused(let builtIn):
            try await write(builtIn.usage)
            return true
        case .builtIn(.help):
            try await write(
                "help      List commands\nabout     Show system information\nversion   Show system version\nshutdown  Power off\n"
            )
            return true
        case .builtIn(.about): operation = .summary
        case .builtIn(.shutdown): operation = .powerOff
        case .program(let words): operation = .launch(ShellLaunch(words))
        }

        try await output.send(.request(operation))
        guard case .completion(let result) = try await input.receive() else { return false }
        switch result {
        case .refused: try await write("Permission denied.\n")
        case .unknown: try await write("Unknown command. Type help for commands.\n")
        case .invalid: try await write("Invalid command.\n")
        case .done:
            if case .powerOff = operation { return false }
        case .failed, .cancelled: break
        }
        return true
    }

    /// Split long replies into the same bounded values as echo.
    fileprivate func write(_ text: String) async throws(ChannelError) {
        var run = ShellBytes()
        for byte in text.utf8 {
            if run.isFull {
                try await output.send(.text(run))
                run = ShellBytes()
            }
            guard run.append(byte) else { return }
        }
        if run.count > 0 { try await output.send(.text(run)) }
    }
}

extension Command.BuiltIn {
    /// What the user reads instead of the command's effect when it was given operands.
    fileprivate var usage: String {
        switch self {
        case .help: "usage: help\n"
        case .about: "usage: about\n"
        case .shutdown: "usage: shutdown\n"
        }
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
        }
    }
}
