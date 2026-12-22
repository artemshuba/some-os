import Arch
import ProgramLibrary
import ShellSession
import ShellSyntax
import StoreFormat
import Support

/// The profile grants operations to one server endpoint. A name in a message grants nothing.
struct ShellRights {
    let summary: Bool

    /// The public commands, granted or not. A name outside them is unknown.
    let catalog: [ShellProgram]

    /// The programs of the catalog this session may launch.
    let launches: [BundledProgram]
    let powerOff: Bool

    /// Whether this session may launch what is installed on the data disk. Which programs there are, the disk says.
    /// That it may run them, only this does.
    var launchesInstalled = false

    /// The console may launch every command the system ships.
    static var interactive: Self {
        Self(
            summary: true, catalog: ShellProgram.shipped, launches: [.version, .greet, .count], powerOff: true,
            launchesInstalled: true)
    }

    /// A terminal window knows the same commands, and may launch those that need no input: it has none to
    /// give a program.
    static var desktop: Self {
        Self(summary: true, catalog: ShellProgram.shipped, launches: [.version], powerOff: true)
    }

    /// The command at `position` of the system's own, or nil past their end.
    func entry(at position: Int) -> ShellCatalogEntry? {
        catalog.indices.contains(position) ? catalog[position].entry : nil
    }

    /// The line of `help` about the installed `program`. One with the name of a command the system ships is listed
    /// too, though the name never starts it. Never nil: the texts of a ``ProgramEntry`` keep the limits.
    func entry(for program: ProgramEntry) -> ShellCatalogEntry? {
        let name = program.printableName
        let isHidden = catalog.contains { $0.isNamed(name) }

        return ShellCatalogEntry(
            name: name, description: program.description, origin: isHidden ? .hidden : .installed)
    }

    /// The names of `request` that the system does not ship, with their positions: what the data disk may have. None
    /// for a request that is refused whatever the disk has.
    func namesToFind(in request: ShellLaunch) -> [(position: Int, name: StoreName)] {
        guard let stages = request.stages else {
            return []
        }

        var names: [(position: Int, name: StoreName)] = []

        for (position, words) in stages.enumerated() where !catalog.contains(where: { $0.isNamed(words.name) }) {
            // A name longer than any in a store is found nowhere.
            if let name = StoreName(String(decoding: words.name, as: UTF8.self)) {
                names.append((position, name))
            }
        }

        return names
    }

    /// Why this session does not run the installed `program` at `position` of a request; nil when it does.
    func refusal(of program: ProgramEntry, at position: Int) -> ShellResult? {
        guard launchesInstalled else {
            return .refused
        }

        return position == 0 || program.readsInput ? nil : .takesNoInput
    }

    /// Resolves only granted names, before allocating even the writer for a child. The request comes from
    /// the interpreter, so its framing and limits are checked here again, for the whole request first.
    /// Then each command in turn: its name, this session's right to it, its program in the image, and,
    /// after a bar, that it reads. The first refusal refuses the whole request.
    ///
    /// `installed` has what the data disk has under the names of ``namesToFind(in:)``, each at its position. A
    /// command of the system's comes first: no program of the disk takes its name.
    func decision(on request: ShellLaunch, installed: [ProgramEntry?] = []) -> LaunchDecision {
        guard let stages = request.stages else {
            return .refused(.invalid, stage: nil)
        }

        let arguments = stages.compactMap { BoxArguments($0.all) }

        guard arguments.count == stages.count else {
            return .refused(.invalid, stage: nil)
        }

        var granted: [LaunchDecision.Stage] = []

        for (position, words) in stages.enumerated() {
            guard let command = catalog.first(where: { $0.isNamed(words.name) }) else {
                guard position < installed.count, let program = installed[position] else {
                    return .refused(.unknown, stage: position)
                }

                if let refusal = refusal(of: program, at: position) {
                    return .refused(refusal, stage: position)
                }

                granted.append(
                    LaunchDecision.Stage(
                        name: words.name, program: .installed(program), words: arguments[position]))
                continue
            }

            guard launches.contains(command.program) else {
                return .refused(.refused, stage: position)
            }

            guard command.program.bytes != nil else {
                return .refused(.unavailable, stage: position)
            }

            // Nobody would hold the reading end, and the command before would wait for ever.
            guard position == 0 || command.readsInput else {
                return .refused(.takesNoInput, stage: position)
            }

            granted.append(
                LaunchDecision.Stage(name: words.name, program: .shipped(command), words: arguments[position]))
        }

        return .granted(granted)
    }
}
