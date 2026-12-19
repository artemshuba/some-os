import Arch

/// A command the session can launch, with its trusted diagnostic name.
struct ShellProgram {
    let program: BundledProgram
    let name: StaticString

    static var version: ShellProgram { ShellProgram(program: .version, name: "version") }
}

/// The profile grants operations to one server endpoint. A number in a message grants nothing.
struct ShellRights {
    let summary: Bool
    let programs: [ShellProgram]
    let powerOff: Bool

    /// The console and the desktop terminal expose the same operations.
    static var interactive: Self { Self(summary: true, programs: [.version], powerOff: true) }
}
