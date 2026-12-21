import Arch

/// Commands of the session fixture alone.
extension ShellProgram {
    /// Takes memory until it is stopped for it. Listed as a reader, though it never reads, so that it can follow
    /// a bar and fault there.
    static var exhaustion: ShellProgram {
        ShellProgram(program: .exhaustion, name: "exhaustion", description: "Fill the memory", readsInput: true)
    }

    /// Reads, or fills its streams, as its operand says.
    static var reader: ShellProgram {
        ShellProgram(program: .reader, name: "reader", description: "Say what was read", readsInput: true)
    }

    /// Writes without end.
    static var flooder: ShellProgram {
        ShellProgram(program: .flooder, name: "flooder", description: "Write without end")
    }
}
