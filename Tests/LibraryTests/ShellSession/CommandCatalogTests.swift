import Foundation
import ShellSession
import ShellSyntax
import Testing

/// The commands a session offers are declared beside the kernel's code (System/Sessions/ShellProgram.swift),
/// and the programs behind them in the inventory of the program rules (mk/programs.mk). The kernel's
/// sources do not build for the host, so both are read as text: every command must name a program the
/// product carries, every such program must have one command, and what `help` shows must fit its message.
struct CommandCatalogTests {
    /// One `static var` of `ShellProgram` that makes a command.
    private struct Command {
        let variable: String
        let program: String
        let name: String
        let description: String
    }

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The group of the programs the product carries.
    private static let shippedGroup = "commands"

    @Test func everyShippedProgramHasOneCommandOfItsName() throws {
        let commands = try Self.commands()

        #expect(!commands.isEmpty)
        #expect(commands.map(\.program).sorted() == (try Self.shippedPrograms()).sorted())

        for command in commands {
            #expect(command.name == command.program, "a second name for \(command.program)")
            #expect(command.variable == command.program)
        }
    }

    @Test func theCatalogListsEachCommandOnce() throws {
        let commands = try Self.commands()
        let listed = try Self.listedVariables()

        #expect(listed.count <= ShellLimits.catalogEntryCount)
        #expect(listed.sorted() == commands.map(\.variable).sorted())
        #expect(Set(commands.map(\.name)).count == commands.count)
    }

    @Test func everyCommandFitsItsMessageAndTheGrammar() throws {
        for command in try Self.commands() {
            let name = Array(command.name.utf8)

            #expect(ShellCatalogEntry(name: name, description: Array(command.description.utf8)) != nil)
            #expect(ShellSyntax.Command.builtIn(named: name) == nil, "\(command.name) is the interpreter's own")
            #expect(ShellSyntax.Command.parse(name) == .programs([try CommandWords([name])]))
        }
    }

    // MARK: - Declarations

    private static func source(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private static func commands() throws -> [Command] {
        // Spread over lines, the expression ignores its own spaces.
        let declaration =
            #/
            static\svar\s(\w+):\sShellProgram\s\{\s*
            ShellProgram\(\s*program:\s\.(\w+),\s*
            name:\s"([^"]*)",\s*
            description:\s"([^"]*)"
            /#

        return try source("System/Sessions/ShellProgram.swift").matches(of: declaration).map { match in
            Command(
                variable: String(match.1), program: String(match.2), name: String(match.3),
                description: String(match.4))
        }
    }

    /// The variables of `ShellProgram.shipped`, in its order.
    private static func listedVariables() throws -> [String] {
        let list = #/static var shipped: \[ShellProgram\] \{\s*\[([^\]]*)\]/#
        let match = try #require(try source("System/Sessions/ShellProgram.swift").firstMatch(of: list))

        return match.1.split(separator: ",").map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: ". \n"))
        }
    }

    private static func shippedPrograms() throws -> [String] {
        try source("mk/programs.mk").split(separator: "\n").compactMap { line in
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)

            guard line.hasPrefix("$(call program,"), fields.count > 5,
                fields[5].split(separator: " ").contains(Substring(shippedGroup))
            else {
                return nil
            }

            return String(fields[2])
        }
    }
}
