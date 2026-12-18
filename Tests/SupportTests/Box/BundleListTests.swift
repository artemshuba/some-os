import Foundation
import Testing

/// The kernel's programs are listed twice: BUNDLED_PROGRAMS in the program rules, which the bundle's table
/// is made from, and `BundledProgram`'s cases, whose raw values index that table. Both lists must
/// name the same programs in the same order, and every program source must be in them.
struct BundleListTests {
    /// The repository, whose root is four folders up from this file.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test func theMakefilesListIsTheEnumsCases() throws {
        let listed = try Self.makefileList()

        #expect(!listed.isEmpty)
        #expect(listed == (try Self.enumCases(in: "aarch64")))
    }

    @Test func hostedStubIncludesTheSamePrograms() throws {
        #expect(try Self.enumCases(in: "host-stub") == Self.enumCases(in: "aarch64"))
    }

    @Test func everyProgramSourceIsBundled() throws {
        let listed = Set(try Self.makefileList())
        let manager = FileManager.default
        var sources: [String] = []

        for (folder, extensions) in [
            ("Programs", ["S", "c"]), ("Programs/standard", ["c"]), ("Programs/swift", ["swift"]),
        ] {
            let names = try manager.contentsOfDirectory(atPath: Self.root.appendingPathComponent(folder).path)
            sources += names.filter { extensions.contains(($0 as NSString).pathExtension) }
                .map { ($0 as NSString).deletingPathExtension }
        }

        #expect(Set(sources) == listed, "each program source has one bundle entry")
        #expect(sources.count == listed.count, "no two sources share a name")
    }

    /// The names of `BUNDLED_PROGRAMS := ...` in the program rules the Makefile includes, with its continued
    /// lines.
    private static func makefileList() throws -> [String] {
        let text = try String(contentsOf: root.appendingPathComponent("mk/programs.mk"), encoding: .utf8)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)

        guard let start = lines.firstIndex(where: { $0.hasPrefix("BUNDLED_PROGRAMS :=") }) else {
            return []
        }

        var words: [String] = []

        for line in lines[start...] {
            let content =
                line.hasPrefix("BUNDLED_PROGRAMS :=") ? line.dropFirst("BUNDLED_PROGRAMS :=".count) : line[...]
            words += content.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init).filter { $0 != "\\" }

            if !line.hasSuffix("\\") {
                break
            }
        }

        return words
    }

    /// The case names of `BundledProgram`, in order.
    private static func enumCases(in architecture: String) throws -> [String] {
        let url = root.appendingPathComponent("Kernel/Arch/\(architecture)/Box/BundledProgram.swift")
        let text = try String(contentsOf: url, encoding: .utf8)

        return text.split(separator: "\n").compactMap { line in
            let words = line.split(separator: " ")
            return words.count == 2 && words[0] == "case" ? String(words[1]) : nil
        }
    }
}
