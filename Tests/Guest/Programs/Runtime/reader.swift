/// Reads its input in the way its operand names, and says what it got: `echo`, `typed`, `prompt` or
/// `diagnose`. With `fill` it reads nothing and fills both of its streams.
///
/// `InputDemonstration` gives it the operand and the input, and the boot test compares the lines.
/// Change all three together. The session test uses some of the operands too (`Tests/UEFI/session.py`).
@main
struct Reader {
    /// How many times `typed` reads.
    private static let typedReadCount = 4

    /// The status `diagnose` exits with.
    private static let usageStatus: Int32 = 2

    /// How many bytes a console channel holds (`ConsoleChannel`).
    private static let channelByteCount = 256

    static func main() {
        let arguments = CommandLine.arguments

        // Comparing strings needs Unicode tables, which a program does not have. The first letters differ.
        switch arguments.dropFirst().first?.utf8.first {
        case UInt8(ascii: "e"): echo()
        case UInt8(ascii: "t"): readTyped()
        case UInt8(ascii: "p"): prompt()
        case UInt8(ascii: "f"): fill()
        default: diagnose()
        }
    }

    /// Repeats every line until the input ends.
    private static func echo() {
        while let line = readLine() {
            print("[\(line)]")
        }

        print("ended")
    }

    /// Reads a few lines with their line feeds, and says what each read gave.
    private static func readTyped() {
        for _ in 0..<typedReadCount {
            do throws(InputError) {
                if let line = try StandardInput.readLine(strippingNewline: false) {
                    print("line of \(line.utf8.count)")
                } else {
                    print("ended")
                }
            } catch {
                switch error {
                case .unavailable: print("unavailable")
                case .lineDiscarded: print("discarded")
                case .refused: print("refused")
                }
            }
        }
    }

    /// Asks on an unfinished line, then finishes it.
    private static func prompt() {
        print("Name: ", terminator: "")
        let name = readLine() ?? "nobody"
        print("hello \(name)")
    }

    /// Writes as much output as its channel holds, then four times as many diagnostics: with nobody reading,
    /// it waits with both channels full, and its channel emptied once does not let it finish.
    private static func fill() {
        var diagnostics = StandardError()
        print(String(repeating: "o", count: channelByteCount - 1))
        print(String(repeating: "e", count: 4 * channelByteCount - 1), to: &diagnostics)
    }

    /// Writes to both streams, leaves a line of output unfinished, and exits with a status of its own.
    private static func diagnose() {
        var diagnostics = StandardError()
        print("half a line", terminator: "")
        print("usage: ", terminator: "", to: &diagnostics)
        print("reader", to: &diagnostics)
        exit(usageStatus)
    }
}
