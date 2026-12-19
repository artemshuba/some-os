import Arch
import ShellSession
import ShellSyntax
import Support

/// The profile grants operations to one server endpoint. A name in a message grants nothing.
struct ShellRights {
    let summary: Bool

    /// The public commands, granted or not. A name outside them is unknown.
    let catalog: [ShellProgram]

    /// The programs of the catalog this session may launch.
    let launches: [BundledProgram]
    let powerOff: Bool

    /// The console and the desktop terminal expose the same operations.
    static var interactive: Self {
        Self(summary: true, catalog: [.version], launches: [.version], powerOff: true)
    }

    /// Resolves only granted names, before allocating even the writer for a child. The request comes from
    /// the interpreter, so its framing and limits are checked here again.
    func decision(on request: ShellLaunch) -> LaunchDecision {
        guard let words = request.words, let arguments = BoxArguments(words.all) else {
            return .refused(.invalid)
        }

        guard let command = catalog.first(where: { $0.isNamed(words.name) }) else {
            return .refused(.unknown)
        }

        guard launches.contains(command.program) else {
            return .refused(.refused)
        }

        return .granted(command, arguments)
    }
}
