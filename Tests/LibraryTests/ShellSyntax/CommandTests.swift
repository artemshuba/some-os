import ShellSyntax
import Testing

/// How a complete line is split into words, and which lines are refused as a whole.
struct CommandTests {
    private func parse(_ line: String) -> Command {
        Command.parse(Array(line.utf8))
    }

    /// The program a line asks for, or nil when it asks for anything else.
    private func words(of line: String) -> [String]? {
        guard case .program(let words) = parse(line) else {
            return nil
        }

        return words.all.map { String(decoding: $0, as: UTF8.self) }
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
}
