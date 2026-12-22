#if SELFTEST_SWIFT_APPS
    import Arch
    import Drivers
    import Support

    /// Starts programs with words and without, and says what each made of them: `vector` checks the record
    /// itself, and `arguments` what a Swift program reads from it.
    ///
    /// - Context: The boot thread of the Swift applications test, in each of its rounds.
    struct ArgumentsDemonstration {
        /// The word `vector` expects in x0: its `OWN_WORD`.
        private static let vectorWord: UInt64 = 0x5157

        private static let lineStart: StaticString = "arguments: "
        private static let refusedReason: StaticString = "the words of a test program do not fit their record"

        static func run(writingTo console: inout Drivers.Console) {
            let words = makeWords(["vector", "", "two words"])
            check("vector", with: words, writingTo: &console)
            check("vector without words", with: nil, writingTo: &console)

            // The most operands there can be, one of them empty and one with spaces.
            echo(makeWords(["arguments", "Ada", "Ada Lovelace", "", "\"", "\\", "6", "7", "8"]), writingTo: &console)
            echo(makeWords(["arguments"]), writingTo: &console)
            echo(nil, writingTo: &console)
        }

        private static func makeWords(_ words: [String]) -> BoxArguments {
            guard let words = BoxArguments(words.map { Array($0.utf8) }) else {
                panic(refusedReason)
            }

            return words
        }

        /// Runs `vector`, whose status says which of its checks failed.
        private static func check(
            _ name: StaticString, with words: BoxArguments?, writingTo console: inout Drivers.Console
        ) {
            let box = HardwareDomain.start(name, running: .vector, argument: vectorWord, words: words, handing: [])
            let ending = box.join()
            console.writeDiagnostic(lineStart)
            console.write(name)
            console.write(": ")
            ending.write(to: &console)

            // The boot test matches a prefix. Delimit the status so 10 cannot pass for 1.
            console.write(".\n")
        }

        /// Runs `arguments` and shows every line it prints.
        private static func echo(_ words: BoxArguments?, writingTo console: inout Drivers.Console) {
            let channel = ConsoleChannel(name: "arguments")
            let box = HardwareDomain.start("arguments", running: .arguments, words: words, handing: [.console(channel)])
            channel.drain(into: &console, lineStart: "")

            let ending = box.join()
            console.writeDiagnostic(lineStart)
            ending.write(to: &console)
            console.write(".\n")
        }
    }
#endif
