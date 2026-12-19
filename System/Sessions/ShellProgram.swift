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

    static var version: ShellProgram { ShellProgram(program: .version, name: "version") }

    /// Whether the command is called exactly `name`.
    func isNamed(_ name: [UInt8]) -> Bool {
        var own = NameBytes()
        own.write(self.name)
        return own.bytes == name
    }
}
