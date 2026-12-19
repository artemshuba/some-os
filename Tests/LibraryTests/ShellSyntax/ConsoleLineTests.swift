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

    @Test func anInvalidByteSpoilsItsWholeLineAndNoOther() {
        for byte: UInt8 in [0, 3, 9, 27, 31, 128, 255] {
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
