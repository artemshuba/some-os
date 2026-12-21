import ShellSyntax
import Testing

/// How a complete line is split into words, and which lines are refused as a whole.
struct CommandTests {
    private func parse(_ line: String) -> Command {
        Command.parse(Array(line.utf8))
    }

    /// The program a line asks for, or nil when it asks for anything else or for several.
    private func words(of line: String) -> [String]? {
        guard let stages = stages(of: line), stages.count == 1 else {
            return nil
        }

        return stages[0]
    }

    /// The words of each program a line asks for, or nil when it asks for anything else.
    private func stages(of line: String) -> [[String]]? {
        guard case .programs(let commands) = parse(line) else {
            return nil
        }

        return commands.map { $0.all.map { String(decoding: $0, as: UTF8.self) } }
    }

    @Test func onlySpacesAreNoCommand() {
        #expect(parse("") == .empty)
        #expect(parse("    ") == .empty)
    }

    @Test func builtInsMatchExactlyAndTakeNoOperand() {
        let builtIns: [(String, Command.BuiltIn)] = [("help", .help), ("about", .about), ("shutdown", .shutdown)]

        for (name, builtIn) in builtIns {
            #expect(parse(name) == .builtIn(builtIn))
            #expect(parse("  \(name) ") == .builtIn(builtIn))
            #expect(parse("\"\(name)\"") == .builtIn(builtIn))
            #expect(parse("\(name) now") == .misused(builtIn))
            #expect(parse("\(name) \"\"") == .misused(builtIn))
        }
    }

    @Test func anyOtherNameIsAProgram() {
        for name in ["version", "Help", "shut", "about!", "'help'", "help;"] {
            #expect(words(of: name) == [name])
        }
    }

    @Test func spacesSeparateAndQuotesGroup() {
        #expect(words(of: "greet Ada") == ["greet", "Ada"])
        #expect(words(of: "  greet   Ada  Lovelace ") == ["greet", "Ada", "Lovelace"])
        #expect(words(of: "greet \"Ada Lovelace\"") == ["greet", "Ada Lovelace"])
        #expect(words(of: "greet A\"da L\"ove\"lace\"") == ["greet", "Ada Lovelace"])
        #expect(words(of: "greet 'Ada Lovelace'") == ["greet", "'Ada", "Lovelace'"])
    }

    @Test func anEmptyQuotedWordIsAnOperand() {
        #expect(words(of: "greet \"\"") == ["greet", ""])
        #expect(words(of: "greet \"\" x \"\"") == ["greet", "", "x", ""])
        #expect(words(of: "greet a\"\"b") == ["greet", "ab"])
    }

    @Test func aBackslashEscapesAQuoteAndItself() {
        #expect(words(of: #"greet \"Ada\""#) == ["greet", "\"Ada\""])
        #expect(words(of: #"greet "a \"b\" \\ c""#) == ["greet", #"a "b" \ c"#])
        #expect(words(of: #"greet \\"#) == ["greet", #"\"#])
    }

    @Test func aMalformedLineIsRefusedWhole() {
        #expect(parse("shutdown \"") == .rejected(.unmatchedQuote))
        #expect(parse("shutdown\"") == .rejected(.unmatchedQuote))
        #expect(parse("shutdown\\") == .rejected(.danglingEscape))
        #expect(parse("greet \"a\\") == .rejected(.danglingEscape))
        #expect(parse(#"greet \n"#) == .rejected(.unsupportedEscape))
        #expect(parse("help\u{0}") == .rejected(.invalidByte))
        #expect(parse("greet \u{E9}") == .rejected(.invalidByte))
    }

    @Test func theNameHasFrom1To32Bytes() {
        let longest = String(repeating: "n", count: 32)

        #expect(words(of: longest) == [longest])
        #expect(parse(longest + "n") == .rejected(.invalidName))
        #expect(parse("\"\" operand") == .rejected(.invalidName))
    }

    @Test func eightOperandsAreTheMost() {
        for count in [0, 1, 8] {
            #expect(words(of: "greet" + String(repeating: " x", count: count))?.count == count + 1)
        }

        #expect(parse("greet" + String(repeating: " x", count: 9)) == .rejected(.tooManyOperands))
    }

    @Test func theWordsFitInTheirPackedSize() throws {
        // A name of one byte and a NUL leave 94, of which the operand's own NUL takes one.
        let name = [UInt8(ascii: "n")]
        let exact = [UInt8](repeating: UInt8(ascii: "x"), count: 93)

        #expect(try CommandWords([name, exact]).operands == [exact])
        #expect(throws: SyntaxProblem.tooLong) { try CommandWords([name, exact + [UInt8(ascii: "x")]]) }
    }

    @Test func noWordsAreNoCommand() {
        #expect(throws: SyntaxProblem.invalidName) { try CommandWords([]) }
    }

    @Test func aBarJoinsProgramsWithOrWithoutSpaces() {
        #expect(stages(of: "version | count") == [["version"], ["count"]])
        #expect(stages(of: "version|count") == [["version"], ["count"]])
        #expect(stages(of: " greet Ada |greet| count ") == [["greet", "Ada"], ["greet"], ["count"]])
        #expect(stages(of: "a|b|c|d") == [["a"], ["b"], ["c"], ["d"]])
    }

    @Test func aBarInQuotesIsAnOrdinaryCharacter() {
        #expect(words(of: "greet \"a|b\"") == ["greet", "a|b"])
        #expect(words(of: "greet \"|\"") == ["greet", "|"])
        #expect(stages(of: "greet a|b") == [["greet", "a"], ["b"]])
        #expect(parse(#"greet a\|b"#) == .rejected(.unsupportedEscape))
    }

    @Test func everyBarNeedsACommandOnEachSide() {
        for line in ["|", "version |", "| count", "version || count", "version | | count", "  |  "] {
            #expect(parse(line) == .rejected(.missingStage), "\(line)")
        }
    }

    @Test func fourCommandsAreTheMost() {
        #expect(parse("a|b|c|d|e") == .rejected(.tooManyStages))
        #expect(parse("a|b|c|d||") == .rejected(.tooManyStages))
    }

    @Test func builtInsCannotBeJoined() {
        #expect(parse("help | count") == .rejected(.joinedBuiltIn(.help)))
        #expect(parse("version | shutdown") == .rejected(.joinedBuiltIn(.shutdown)))
        #expect(parse("about now | count") == .rejected(.joinedBuiltIn(.about)))
    }

    @Test func eachCommandKeepsItsOwnLimits() {
        #expect(parse("version | count" + String(repeating: " x", count: 9)) == .rejected(.tooManyOperands))
        #expect(parse("version | " + String(repeating: "n", count: 33)) == .rejected(.invalidName))
        #expect(stages(of: "greet" + String(repeating: " x", count: 8) + " | count")?.first?.count == 9)
    }

    @Test func joinedWordsShareOnePackedSize() throws {
        // Each command fits alone, and the two do not fit together.
        let half = String(repeating: "x", count: 46)
        let first = try CommandWords([Array("a".utf8), Array(half.utf8)])
        let second = try CommandWords([Array("b".utf8), Array(half.utf8)])

        #expect(first.packedByteCount + second.packedByteCount > CommandLimits.packedByteCount)
        #expect(parse("a \(half) | b \(half)") == .rejected(.tooLong))
    }
}
