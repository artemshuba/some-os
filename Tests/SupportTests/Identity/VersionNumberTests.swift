import Foundation
import Testing

@testable import Support

/// The grammar of the system's version and the order of versions, which the Swift programs' `ProcessInfo`
/// relies on, and the version the system is built with, read from its source.
@Suite struct VersionNumberTests {
    /// The repository, whose root is four folders up from this file.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Where the system's version is written, and how its line starts and ends there.
    private static let identityPath = "Kernel/someOS/SystemIdentity.swift"
    private static let versionLineStart = "public static let version: StaticString = \""
    private static let versionLineEnd = "\""

    /// Texts with the numbers they spell.
    private static let accepted: [(text: String, version: VersionNumber)] = [
        ("0.1.0", VersionNumber(major: 0, minor: 1, patch: 0)),
        ("0.1.0-dev", VersionNumber(major: 0, minor: 1, patch: 0)),
        ("1.10.3", VersionNumber(major: 1, minor: 10, patch: 3)),
        ("12.0.7-rc.1", VersionNumber(major: 12, minor: 0, patch: 7)),
        ("2.3.4-alpha-2.B", VersionNumber(major: 2, minor: 3, patch: 4)),
        ("007.08.09", VersionNumber(major: 7, minor: 8, patch: 9)),
        ("\(Int.max).\(Int.max).\(Int.max)", VersionNumber(major: .max, minor: .max, patch: .max)),
    ]

    /// Texts that are not versions, with the first place each leaves the grammar.
    private static let refused: [(text: String, error: VersionFormatError)] = [
        ("", .empty(.major)),
        (".1.0", .empty(.major)),
        ("1..0", .empty(.minor)),
        ("1.2.", .empty(.patch)),
        ("1", .missing(.minor)),
        ("1.2", .missing(.patch)),
        ("1.2.3.4", .extraPart),
        ("1.2.3-", .emptySuffix),
        ("1.2.3-a_b", .badSuffix),
        ("1.2.3-dev ", .badSuffix),
        ("-1.0.0", .unexpectedByte(.major)),
        ("1.-2.0", .unexpectedByte(.minor)),
        ("1.2.-3", .unexpectedByte(.patch)),
        ("1.2.3+4", .unexpectedByte(.patch)),
        ("v1.2.3", .unexpectedByte(.major)),
        ("1a.2.3", .unexpectedByte(.major)),
        ("9223372036854775808.0.0", .overflow(.major)),
        ("0.99999999999999999999.0", .overflow(.minor)),
        ("0.0.9223372036854775808", .overflow(.patch)),
    ]

    @Test func versionsGiveTheirNumbers() throws {
        for (text, version) in Self.accepted {
            #expect(try VersionNumber(parsing: text.utf8) == version, "\(text)")
        }
    }

    @Test func emptyPartsAreRefused() {
        for (text, error) in Self.refused where Self.isEmptyPart(error) {
            #expect(throws: error, "\(text)") { try VersionNumber(parsing: text.utf8) }
        }
    }

    @Test func otherTextsAreRefusedWhereTheyGoWrong() {
        for (text, error) in Self.refused where !Self.isEmptyPart(error) {
            #expect(throws: error, "\(text)") { try VersionNumber(parsing: text.utf8) }
        }
    }

    @Test func aLaterPartCountsOnlyWhenTheEarlierOnesAreEqual() {
        let version = VersionNumber(major: 1, minor: 10, patch: 3)

        #expect(version.isAtLeast(VersionNumber(major: 1, minor: 9, patch: 9)))
        #expect(!VersionNumber(major: 1, minor: 9, patch: 9).isAtLeast(version))
        #expect(version.isAtLeast(VersionNumber(major: 0, minor: .max, patch: .max)))
        #expect(!version.isAtLeast(VersionNumber(major: 2, minor: 0, patch: 0)))
        #expect(!version.isAtLeast(VersionNumber(major: 1, minor: 11, patch: 0)))
        #expect(!version.isAtLeast(VersionNumber(major: 1, minor: 10, patch: 4)))
        #expect(version.isAtLeast(VersionNumber(major: 1, minor: 10, patch: 2)))
        #expect(version.isAtLeast(VersionNumber(major: 0, minor: 0, patch: 0)))
    }

    @Test func everyVersionIsAtLeastItself() {
        for (_, version) in Self.accepted {
            #expect(version.isAtLeast(version))
        }
    }

    @Test func extremeNumbersCompareWithoutOverflow() {
        let highest = VersionNumber(major: .max, minor: .max, patch: .max)
        let lowest = VersionNumber(major: .min, minor: .min, patch: .min)

        #expect(highest.isAtLeast(lowest))
        #expect(!lowest.isAtLeast(highest))
    }

    @Test func theSystemsOwnVersionIsOne() throws {
        let source = try String(contentsOf: Self.root.appendingPathComponent(Self.identityPath), encoding: .utf8)
        let lines = source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let versions = lines.filter { $0.hasPrefix(Self.versionLineStart) && $0.hasSuffix(Self.versionLineEnd) }
            .map { $0.dropFirst(Self.versionLineStart.count).dropLast(Self.versionLineEnd.count) }
        try #require(versions.count == 1, "one version literal in \(Self.identityPath)")

        #expect(throws: Never.self) { try VersionNumber(parsing: versions[0].utf8) }
    }

    /// Whether `error` is the one for a part without digits.
    private static func isEmptyPart(_ error: VersionFormatError) -> Bool {
        switch error {
        case .empty:
            true
        default:
            false
        }
    }
}
