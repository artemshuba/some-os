import ProgramLibrary
import StoreFormat
import Testing

/// What a session sees of a program on a disk that nobody vouches for.
@Suite struct ProgramEntryTests {
    @Test func aDescriptionIsAsLongAsACatalogShows() throws {
        let limit = ProgramEntry.descriptionByteCount
        let text = String(repeating: "a", count: limit)

        #expect(try Self.entry(described: text).description == Array(text.utf8))
        #expect(try Self.entry(described: text + "b").description == Array(text.utf8))
    }

    @Test func whatAConsoleWouldNotPrintIsReplaced() throws {
        #expect(try Self.entry(described: "a\u{1B}[2J\nb\u{7F}").description == Array("a?[2J?b?".utf8))
        #expect(try Self.entry(described: "é").description == Array("??".utf8))
        #expect(try Self.entry(named: "a\tb").printableName == Array("a?b".utf8))
    }

    @Test func aProgramWithoutADescriptionHasOne() throws {
        #expect(try Self.entry(described: "").description == Array("No description".utf8))
    }

    @Test func anImageIsNotReadUnlessItMayBeTheOneListed() throws {
        let limit = InstalledProgram.maximumImageByteCount

        #expect(try Self.program(byteCount: limit).refusal(ofImageWith: limit) == nil)
        #expect(try Self.program(byteCount: limit).refusal(ofImageWith: limit - 1) == .incomplete)
        #expect(try Self.program(byteCount: limit).refusal(ofImageWith: nil) == .incomplete)
        #expect(try Self.program(byteCount: 0).refusal(ofImageWith: 0) == .incomplete)
        #expect(try Self.program(byteCount: limit + 1).refusal(ofImageWith: limit + 1) == .tooLarge)
        #expect(try Self.program(byteCount: .max).refusal(ofImageWith: nil) == .tooLarge)
    }

    private static func entry(named name: String = "stamp", described description: String = "") throws -> ProgramEntry {
        ProgramEntry(try program(named: name, described: description))
    }

    private static func program(
        named name: String = "stamp", described description: String = "", byteCount: UInt64 = 1
    ) throws -> InstalledProgram {
        let storeName = try #require(StoreName(name))
        let program = InstalledProgram(
            name: storeName, description: description, readsInput: false, imageByteCount: byteCount,
            imageDigest: SHA256.digest(of: [UInt8](description.utf8).span))

        return try #require(program)
    }
}
