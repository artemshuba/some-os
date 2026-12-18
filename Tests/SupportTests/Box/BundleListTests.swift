import Foundation
import Testing

/// The kernel's programs are declared twice: once each in the inventory of the program rules
/// (mk/programs.mk), which the bundle's table is made from, and as `BundledProgram`'s cases, whose raw
/// values are the programs' IDs. Both must name the same programs with the same IDs, every program source
/// must be declared, and each declaration must name its runtime and inputs as its files are.
struct BundleListTests {
    /// One `$(call program,ID,name,runtime,source,groups,extra linker scripts)` of the inventory.
    private struct Declaration {
        let id: UInt64
        let name: String
        let runtime: String
        let source: String
        let groups: [String]
        let scripts: [String]
    }

    /// The repository, whose root is four folders up from this file.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// How a declaration starts and ends, and how many fields it has.
    private static let declarationPrefix = "$(call program,"
    private static let declarationSuffix = ")"
    private static let declarationFields = 6

    /// The folders of program sources: the commands the system ships and the programs only tests run.
    private static let programFolders = ["Commands", "Tests/Guest/Programs"]

    /// The runtimes a program source may be on, by its extension.
    private static let runtimes: [String: Set<String>] = [
        "S": ["asm"], "c": ["c", "picolibc"], "swift": ["swift"],
    ]

    @Test func theInventoryIsTheEnumsCases() throws {
        let declared = try Self.inventory().map { ($0.name, $0.id) }

        #expect(!declared.isEmpty)
        #expect(declared.map(\.0) == (try Self.enumCases(in: "aarch64")).map(\.0))
        #expect(declared.map(\.1) == (try Self.enumCases(in: "aarch64")).map(\.1))
    }

    @Test func hostedStubHasTheSameCasesAndIDs() throws {
        let stub = try Self.enumCases(in: "host-stub")
        let bundle = try Self.enumCases(in: "aarch64")

        #expect(stub.map(\.0) == bundle.map(\.0))
        #expect(stub.map(\.1) == bundle.map(\.1))
    }

    /// The bundle's table lists the programs in the order of the declarations, so the IDs rise in that
    /// order. They may skip a removed program's ID.
    @Test func theIDsRiseInTheOrderOfTheDeclarations() throws {
        let ids = try Self.inventory().map(\.id)

        #expect(zip(ids, ids.dropFirst()).allSatisfy { $0 < $1 })
    }

    /// Anchors the inventory does not derive: the IDs and groups the product and its probes rely on.
    @Test func theCommandsAndTheProbeKeepTheirIDsAndGroups() throws {
        let byName = Dictionary(uniqueKeysWithValues: try Self.inventory().map { ($0.name, $0) })

        #expect(byName["first"]?.id == 0)
        #expect(byName["hello"]?.id == 8)
        #expect(byName["version"]?.id == 16)
        #expect(byName["identity"]?.id == 24)
        #expect(byName["version"]?.groups == ["commands", "swift-apps"])
        #expect(byName["hello"]?.groups == ["direct", "efi-probe"])
        #expect(byName["heapedge"]?.scripts == ["Tests/Guest/Programs/Memory/heapedge.ld"])
        #expect(byName["version"]?.source == "Commands/Version/Version.swift")
    }

    @Test func everyProgramSourceIsDeclaredWithItsRuntime() throws {
        let inventory = try Self.inventory()
        let sources = try Self.programSources()

        #expect(Set(inventory.map(\.source)) == Set(sources.keys), "each program source has one declaration")
        #expect(Set(inventory.map(\.source)).count == inventory.count, "no two programs share a source")

        for declaration in inventory {
            #expect(sources[declaration.source]?.contains(declaration.runtime) == true, "\(declaration.name)'s runtime")
        }
    }

    @Test func everyExtraLinkerScriptIsThere() throws {
        for declaration in try Self.inventory() {
            for script in declaration.scripts {
                #expect(script.hasSuffix(".ld"), "\(declaration.name): \(script)")
                #expect(FileManager.default.fileExists(atPath: Self.root.appendingPathComponent(script).path))
            }
        }
    }

    /// The declarations of the inventory, in order. A line that starts as one and is not one fails the test.
    private static func inventory() throws -> [Declaration] {
        let text = try String(contentsOf: root.appendingPathComponent("mk/programs.mk"), encoding: .utf8)
        var declarations: [Declaration] = []

        for line in text.split(separator: "\n") where line.hasPrefix(declarationPrefix) {
            let fields = line.dropFirst(declarationPrefix.count).dropLast(declarationSuffix.count)
                .split(separator: ",", omittingEmptySubsequences: false).map(String.init)

            guard line.hasSuffix(declarationSuffix), fields.count == declarationFields, let id = UInt64(fields[0])
            else {
                Issue.record("not a declaration: \(line)")
                continue
            }

            declarations.append(
                Declaration(
                    id: id, name: fields[1], runtime: fields[2], source: fields[3],
                    groups: fields[4].split(separator: " ").map(String.init),
                    scripts: fields[5].split(separator: " ").map(String.init)))
        }

        return declarations
    }

    /// Every program source below the program folders, with the runtimes its extension allows.
    private static func programSources() throws -> [String: Set<String>] {
        let manager = FileManager.default
        var sources: [String: Set<String>] = [:]

        for folder in programFolders {
            let paths = try manager.subpathsOfDirectory(atPath: root.appendingPathComponent(folder).path)

            for path in paths {
                if let allowed = runtimes[(path as NSString).pathExtension] {
                    sources["\(folder)/\(path)"] = allowed
                }
            }
        }

        return sources
    }

    /// The case names of `BundledProgram` and their raw values, in order.
    private static func enumCases(in architecture: String) throws -> [(String, UInt64)] {
        let url = root.appendingPathComponent("Kernel/Arch/\(architecture)/Box/BundledProgram.swift")
        let text = try String(contentsOf: url, encoding: .utf8)

        return text.split(separator: "\n").compactMap { line in
            let words = line.split(separator: " ")

            guard words.count == 4, words[0] == "case", words[2] == "=", let value = UInt64(words[3]) else {
                return nil
            }

            return (String(words[1]), value)
        }
    }
}
