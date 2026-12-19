import ShellSession
import ShellSyntax
import Testing

/// What survives the packed form of a launch, and what the session refuses to unpack.
struct ShellLaunchTests {
    private func bytes(_ text: String) -> [UInt8] {
        Array(text.utf8)
    }

    @Test func wordsComeBackAsTheyWent() throws {
        for words in [["greet"], ["greet", "Ada Lovelace"], ["greet", "", "x", ""], ["n", "\"", "\\"]] {
            let command = try CommandWords(words.map(bytes))
            #expect(ShellLaunch(command).words == command)
        }
    }

    @Test func theLongestWordsFit() throws {
        let command = try CommandWords([bytes("n"), bytes(String(repeating: "x", count: 93))])

        #expect(ShellLaunch(command).words == command)
    }

    @Test func countsThatDisagreeWithTheBytesAreRefused() {
        let name = bytes("version")

        for wordCount in [-1, 0, 2, .max] {
            #expect(ShellLaunch(unchecked: [name], wordCount: wordCount).words == nil)
        }

        // Seven bytes leave out the terminator, nine add an empty word.
        for byteCount in [-1, 0, 7, 9, 97, .max] {
            #expect(ShellLaunch(unchecked: [name], byteCount: byteCount).words == nil)
        }
    }

    @Test func wordsThatBreakALimitAreRefused() {
        let name = bytes("version")

        #expect(ShellLaunch(unchecked: []).words == nil)
        #expect(ShellLaunch(unchecked: [[], name]).words == nil)
        #expect(ShellLaunch(unchecked: [bytes(String(repeating: "n", count: 33))]).words == nil)
        #expect(ShellLaunch(unchecked: [name] + Array(repeating: [], count: 9)).words == nil)
        #expect(ShellLaunch(unchecked: [name, [0x80]]).words == nil)
        #expect(ShellLaunch(unchecked: [name, [0x1F]]).words == nil)

        // Cut off at the end of the fixed array, the last word has no terminator.
        #expect(ShellLaunch(unchecked: [name, [UInt8](repeating: 0x78, count: 90)]).words == nil)
    }
}
