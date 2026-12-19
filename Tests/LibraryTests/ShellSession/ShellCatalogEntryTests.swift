import ShellSession
import Testing

/// What an entry of the catalog keeps, and which names and descriptions it refuses.
struct ShellCatalogEntryTests {
    private func bytes(_ text: String) -> [UInt8] {
        Array(text.utf8)
    }

    @Test func bothTextsComeBackAsTheyWent() throws {
        let longest = (String(repeating: "n", count: 32), String(repeating: "d", count: 48))

        for (name, description) in [("greet", "Greet someone by name"), ("n", "d"), longest] {
            let entry = try #require(ShellCatalogEntry(name: bytes(name), description: bytes(description)))
            #expect(entry.name == bytes(name))
            #expect(entry.description == bytes(description))
        }
    }

    @Test func textsThatBreakALimitAreRefused() {
        let tooLong = [(String(repeating: "n", count: 33), "d"), ("n", String(repeating: "d", count: 49))]

        for (name, description) in [("", "d"), ("n", ""), ("n\n", "d"), ("n", "d\u{7F}")] + tooLong {
            #expect(ShellCatalogEntry(name: bytes(name), description: bytes(description)) == nil)
        }
    }
}
