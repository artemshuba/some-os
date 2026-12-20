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

    /// The console may launch every command the system ships.
    static var interactive: Self {
        Self(summary: true, catalog: ShellProgram.shipped, launches: [.version, .greet, .count], powerOff: true)
    }

    /// A terminal window knows the same commands, and may launch those that need no input: it has none to
    /// give a program.
    static var desktop: Self {
        Self(summary: true, catalog: ShellProgram.shipped, launches: [.version], powerOff: true)
    }

    /// The command at `position` of the catalog, or nil past its end.
    func entry(at position: Int) -> ShellCatalogEntry? {
        catalog.indices.contains(position) ? catalog[position].entry : nil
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

        guard command.program.bytes != nil else {
            return .refused(.unavailable)
        }

        return .granted(command, arguments)
    }
}
