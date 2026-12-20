import Arch
import ShellSession
import Support

/// A command the session can launch, with its trusted diagnostic name.
struct ShellProgram {
    /// The bytes of a text of the image, to compare with a request or to put in a message.
    private struct TextBytes: ByteSink {
        var bytes: [UInt8] = []

        init(_ text: StaticString) {
            write(text)
        }

        mutating func write(_ byte: UInt8) {
            bytes.append(byte)
        }
    }

    private static let entryReason: StaticString = "a command's name or description breaks its limits"

    /// Every command the system ships, in the order `help` lists them. A host test compares them with the
    /// inventory of programs (CommandCatalogTests).
    static var shipped: [ShellProgram] { [.version, .greet, .count] }

    static var version: ShellProgram {
        ShellProgram(program: .version, name: "version", description: "Show system version")
    }

    static var greet: ShellProgram {
        ShellProgram(program: .greet, name: "greet", description: "Greet someone by name", readsInput: true)
    }

    static var count: ShellProgram {
        ShellProgram(program: .count, name: "count", description: "Count lines of input", readsInput: true)
    }

    let program: BundledProgram
    let name: StaticString

    /// What `help` says the command does.
    let description: StaticString

    /// Whether the program is given the console's input. One that is not never waits for it, and leaves
    /// what was typed to the interpreter.
    var readsInput = false

    /// What the interpreter is told of the command.
    var entry: ShellCatalogEntry {
        let entry = ShellCatalogEntry(name: TextBytes(name).bytes, description: TextBytes(description).bytes)

        guard let entry else {
            panic(Self.entryReason)
        }

        return entry
    }

    /// Whether the command is called exactly `name`.
    func isNamed(_ name: [UInt8]) -> Bool {
        TextBytes(self.name).bytes == name
    }
}
