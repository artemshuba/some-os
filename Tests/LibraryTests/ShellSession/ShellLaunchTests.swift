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
            #expect(ShellLaunch([command]).stages == [command])
        }
    }

    @Test func theLongestWordsFit() throws {
        let command = try CommandWords([bytes("n"), bytes(String(repeating: "x", count: 93))])

        #expect(ShellLaunch([command]).stages == [command])
    }

    @Test func countsThatDisagreeWithTheBytesAreRefused() {
        let name = bytes("version")

        for wordCount in [-1, 0, 2, .max] {
            #expect(ShellLaunch(unchecked: [name], wordCount: wordCount).stages == nil)
        }

        // Seven bytes leave out the terminator, nine add an empty word.
        for byteCount in [-1, 0, 7, 9, 97, .max] {
            #expect(ShellLaunch(unchecked: [name], byteCount: byteCount).stages == nil)
        }
    }

    @Test func stagesComeBackAsTheyWent() throws {
        let stages = try [["greet", "Ada"], ["greet"], ["count"], ["n", ""]].map { try CommandWords($0.map(bytes)) }

        for count in 1...CommandLimits.stageCount {
            #expect(ShellLaunch(Array(stages.prefix(count))).stages == Array(stages.prefix(count)))
        }
    }

    @Test func stageCountsThatDisagreeWithTheWordsAreRefused() {
        let name = [bytes("version")]

        // Too few words for the counts, a word left over, an empty stage, and counts that overflow.
        for counts in [[1, 2], [1], [0, 2], [1, 0, 1], [2, .max], [-1, 3], []] {
            #expect(ShellLaunch(uncheckedStages: [name, name], wordCounts: counts).stages == nil, "\(counts)")
        }

        #expect(ShellLaunch(uncheckedStages: [name, name], wordCounts: [2]).stages?.count == 1)
        #expect(ShellLaunch(uncheckedStages: Array(repeating: name, count: 5)).stages == nil)
        #expect(ShellLaunch(uncheckedStages: [name, [], name]).stages == nil)
    }

    @Test func wordsThatBreakALimitAreRefused() {
        let name = bytes("version")

        #expect(ShellLaunch(unchecked: []).stages == nil)
        #expect(ShellLaunch(unchecked: [[], name]).stages == nil)
        #expect(ShellLaunch(unchecked: [bytes(String(repeating: "n", count: 33))]).stages == nil)
        #expect(ShellLaunch(unchecked: [name] + Array(repeating: [], count: 9)).stages == nil)
        #expect(ShellLaunch(unchecked: [name, [0x80]]).stages == nil)
        #expect(ShellLaunch(unchecked: [name, [0x1F]]).stages == nil)

        // Cut off at the end of the fixed array, the last word has no terminator.
        #expect(ShellLaunch(unchecked: [name, [UInt8](repeating: 0x78, count: 90)]).stages == nil)
    }
}
