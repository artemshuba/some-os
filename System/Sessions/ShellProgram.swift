import Arch
import Support

/// A command the session can launch, with its trusted diagnostic name.
struct ShellProgram {
    /// The bytes of a name, to compare with those of a request.
    private struct NameBytes: ByteSink {
        var bytes: [UInt8] = []

        mutating func write(_ byte: UInt8) {
            bytes.append(byte)
        }
    }

    let program: BundledProgram
    let name: StaticString

    /// Whether the program is given the console's input. One that is not never waits for it, and leaves
    /// what was typed to the interpreter.
    var readsInput = false

    static var version: ShellProgram { ShellProgram(program: .version, name: "version") }
    static var greet: ShellProgram { ShellProgram(program: .greet, name: "greet", readsInput: true) }

    /// Whether the command is called exactly `name`.
    func isNamed(_ name: [UInt8]) -> Bool {
        var own = NameBytes()
        own.write(self.name)
        return own.bytes == name
    }
}
