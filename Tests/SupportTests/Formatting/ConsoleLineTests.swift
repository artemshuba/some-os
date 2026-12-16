import Support
import Testing

/// Terminal input is a byte stream. Check the actions across consecutive lines.
struct ConsoleLineTests {
    private func actions(_ input: String) -> [ConsoleLine.Action] {
        var line = ConsoleLine()
        return input.utf8.map { line.receive($0) }.filter { $0 != .ignore && $0 != .echo }
    }

    @Test func terminatorsAndEditing() {
        #expect(actions("version\r\nversion\n\rhelp\rshutdown\r") == [.version, .version, .empty, .help, .shutdown])
        #expect(actions("\u{8}versiox\u{7f}n\nhelq\u{8}p\n") == [.erase, .version, .erase, .help])
        #expect(actions("nothing\rversion\r") == [.unknown, .version])
    }

    @Test func aboutAcceptsEditingAndRequiresTheEntireLine() {
        #expect(actions("abouu\u{8}t\r\nabout!\nabout\n") == [.erase, .about, .unknown, .about])
    }

    @Test func overflowDiscardsThroughNextTerminator() {
        let full = String(repeating: "x", count: 80)
        #expect(actions(full + "\n" + full + "shutdown\r\nversion\n") == [.unknown, .tooLong, .version])
    }
}
