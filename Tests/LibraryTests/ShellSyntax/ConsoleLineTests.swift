import ShellSyntax
import Testing

struct ConsoleLineTests {
    private func actions(_ input: String) -> [ConsoleLine.Action] {
        var line = ConsoleLine()
        return input.utf8.map { line.receive($0) }.filter { $0 != .ignore && $0 != .echo }
    }

    @Test func terminatorsAndEditing() {
        #expect(actions("version\r\n\n\r") == [.submit(Array("version".utf8)), .submit([]), .submit([])])
        #expect(
            actions("\u{8}versiox\u{7f}n\nhelq\u{8}p\n") == [
                .erase, .submit(Array("version".utf8)), .erase, .submit(Array("help".utf8)),
            ])
        #expect(actions("abouu\u{8}t\r\n") == [.erase, .submit(Array("about".utf8))])
    }

    @Test func splitReturnAndControls() {
        var line = ConsoleLine()
        for byte in "shutdown".utf8 { #expect(line.receive(byte) == .echo) }
        #expect(line.receive(13) == .submit(Array("shutdown".utf8)))
        #expect(line.receive(10) == .ignore)
        #expect(line.receive(10) == .submit([]))
    }

    @Test func overflowDiscardsThroughNextTerminator() {
        for count in [79, 80] {
            let text = String(repeating: "x", count: count)
            #expect(actions(text + "\n") == [.submit(Array(text.utf8))])
        }
        let prefix = "shutdown" + String(repeating: "x", count: 73)
        let erased = String(repeating: "\u{8}", count: 72)
        #expect(actions(prefix + erased + "\u{7f}\r\nversion\n") == [.tooLong, .submit(Array("version".utf8))])
    }

    @Test func anInterruptThrowsAwayOnlyALineThatHoldsSomething() {
        #expect(actions("\u{3}version\n") == [.submit(Array("version".utf8))])
        #expect(actions("shut\u{3}version\n") == [.interrupt, .submit(Array("version".utf8))])
        #expect(actions("\t\u{3}version\n") == [.interrupt, .submit(Array("version".utf8))])
        #expect(actions("x\u{8}\u{3}\n") == [.erase, .submit([])])
    }

    @Test func theEndOfInputMeansNothingToAnEmptyLine() {
        #expect(actions("\u{4}version\n") == [.submit(Array("version".utf8))])
        #expect(actions("x\u{8}\u{4}\u{4}help\n") == [.erase, .submit(Array("help".utf8))])
        #expect(actions("ver\u{4}sion\nhelp\n") == [.invalid, .submit(Array("help".utf8))])
    }

    @Test func aLineCanEndWithoutATerminator() {
        var line = ConsoleLine()
        for byte in "Ada".utf8 { _ = line.receive(byte) }
        #expect(line.finish() == .submit(Array("Ada".utf8)))
        #expect(line.finish() == .submit([]))
        _ = line.receive(0)
        #expect(line.finish() == .invalid)
        #expect(line.finish() == .submit([]))
    }

    @Test func anInvalidByteSpoilsItsWholeLineAndNoOther() {
        for byte: UInt8 in [0, 4, 9, 27, 31, 128, 255] {
            var line = ConsoleLine()
            for prefix in "shut".utf8 { #expect(line.receive(prefix) == .echo) }
            #expect(line.receive(byte) == .ignore)

            // Neither the rest of the line nor an erase brings it back.
            for suffix in "\u{8}down".utf8 { #expect(line.receive(suffix) == .ignore) }
            #expect(line.receive(13) == .invalid)
            #expect(line.receive(10) == .ignore)
            #expect(line.receive(10) == .submit([]))
        }
    }
}
