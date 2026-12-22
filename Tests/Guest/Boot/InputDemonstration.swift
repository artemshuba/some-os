#if SELFTEST_SWIFT_APPS
    import Arch
    import Drivers
    import Support

    /// Gives programs input and says what each made of it: `taker` checks the `read` call itself, `reader`
    /// the Swift runtime's input, diagnostics and exit, and `count` counts lines.
    ///
    /// - Context: The boot thread of the Swift applications test, in each of its rounds.
    struct InputDemonstration {
        /// What the parent does when the program waits for input.
        private enum Step {
            case deliver([UInt8])
            case discardLine
            case close
            case stop
        }

        /// The lines `taker` gets: its `FIRST_BYTE_COUNT`, `SECOND_BYTE_COUNT` and `PATTERN_PERIOD`.
        private static let takerLineByteCounts = [17, 100]
        private static let patternPeriod = 26

        private static let lineFeed = UInt8(ascii: "\n")

        /// The ticks a program gets from one step to the next. It needs a fraction of one.
        private static let stepTickLimit = 50

        private static let lineStart: StaticString = "input: "
        private static let refusedWordsReason: StaticString = "the words of a test program do not fit their record"
        private static let undeliveredReason: StaticString = "a program's input did not take a line it waited for"
        private static let lateReason: StaticString = "a program neither ended nor waited for input in time"

        static func run(writingTo console: inout Drivers.Console) {
            run(
                "taker", .taker, words: [],
                steps: takerLineByteCounts.map { .deliver(patternLine(of: $0)) } + [.discardLine, .close],
                writingTo: &console)

            run(
                "echo", .reader, words: ["reader", "echo"],
                steps: [line("Ada Lovelace"), line(""), .deliver(Array("tail".utf8)), .close], writingTo: &console)
            run(
                "typed", .reader, words: ["reader", "typed"],
                steps: [line("four"), .discardLine, line(""), .close], writingTo: &console)
            run("prompt", .reader, words: ["reader", "prompt"], steps: [line("Ada")], writingTo: &console)
            run("diagnose", .reader, words: ["reader", "diagnose"], steps: [], writingTo: &console)
            run("discard", .reader, words: ["reader", "echo"], steps: [.discardLine], writingTo: &console)
            run("stop", .reader, words: ["reader", "echo"], steps: [line("one"), .stop], writingTo: &console)

            // The last line has no line feed. After a line that was lost there is no number.
            run(
                "count", .count, words: ["count"],
                steps: [line("one"), line(""), .deliver(Array("tail".utf8)), .close], writingTo: &console)
            run("count of nothing", .count, words: ["count"], steps: [.close], writingTo: &console)
            run(
                "count with a lost line", .count, words: ["count"], steps: [line("one"), .discardLine],
                writingTo: &console)
            run("count with an operand", .count, words: ["count", "x"], steps: [], writingTo: &console)

            // With no input at handle 3, a program is refused at once.
            run("echo without input", .reader, words: ["reader", "echo"], steps: nil, writingTo: &console)
            run("typed without input", .reader, words: ["reader", "typed"], steps: nil, writingTo: &console)
            run("count without input", .count, words: ["count"], steps: nil, writingTo: &console)
        }

        private static func line(_ text: String) -> Step {
            .deliver(Array(text.utf8) + [lineFeed])
        }

        /// A line of `byteCount` bytes, the line feed included, in the pattern `taker` checks.
        private static func patternLine(of byteCount: Int) -> [UInt8] {
            (0..<(byteCount - 1)).map { UInt8(ascii: "a") + UInt8($0 % patternPeriod) } + [lineFeed]
        }

        /// Runs `program` with a console, diagnostics and an input, taking one of `steps` each time it
        /// waits; with no input at all when there are no steps. Then shows what it wrote to both, and how
        /// it ended.
        private static func run(
            _ name: StaticString, _ program: BundledProgram, words: [String], steps: [Step]?,
            writingTo console: inout Drivers.Console
        ) {
            let output = ConsoleChannel(name: "output")
            let diagnostics = ConsoleChannel(name: "diagnostics", sharingReadinessWith: output)
            let input = ConsoleInput()
            let isTaker = program == .taker

            // `taker` checks that the handle between its console and its input names nothing.
            let box = HardwareDomain.start(
                name, running: program, words: isTaker ? nil : record(of: words),
                handing: [
                    .console(output), isTaker ? nil : .console(diagnostics), steps == nil ? nil : .input(input),
                ])

            if isTaker {
                diagnostics.closeUnused()
            }

            var written: [UInt8] = []
            var diagnosed: [UInt8] = []
            var remaining = (steps ?? [])[...]
            var ticksLeft = stepTickLimit

            while !output.isFinished || !diagnostics.isFinished {
                // Looked at first: what the program printed before it waited is taken below.
                let isWaiting = input.isWanted
                written += output.takeReady()
                diagnosed += diagnostics.takeReady()

                if isWaiting, let step = remaining.popFirst() {
                    show(written, as: ", before the next step", of: name, to: &console)
                    written = []
                    take(step, with: input, of: box)
                    ticksLeft = stepTickLimit
                    continue
                }

                guard ticksLeft > 0 else {
                    panic(lateReason)
                }

                ticksLeft -= 1
                Scheduler.sleep(ticks: 1)
            }

            let ending = box.join()
            show(written, as: "", of: name, to: &console)
            show(diagnosed, as: ", diagnostics", of: name, to: &console)
            console.writeDiagnostic(lineStart)
            console.write(name)
            console.write(": ")
            ending.write(to: &console)

            // The boot test matches a prefix. Delimit the status so 10 cannot pass for 1.
            console.write(remaining.isEmpty ? ".\n" : ", with input left.\n")
        }

        /// The words a program starts with, its name first.
        static func record(of words: [String]) -> BoxArguments {
            guard let record = BoxArguments(words.map { Array($0.utf8) }) else {
                panic(refusedWordsReason)
            }

            return record
        }

        private static func take(_ step: Step, with input: ConsoleInput, of box: HardwareDomain) {
            switch step {
            case .deliver(let bytes):
                guard input.deliver(bytes) else {
                    panic(undeliveredReason)
                }

            case .discardLine: input.discardLine()
            case .close: input.close()
            case .stop: box.stop()
            }
        }

        /// Writes `bytes` between brackets on one line, each line feed as `|`; nothing when there are none.
        private static func show(
            _ bytes: [UInt8], as kind: StaticString, of name: StaticString, to console: inout Drivers.Console
        ) {
            guard !bytes.isEmpty else {
                return
            }

            console.writeDiagnostic(lineStart)
            console.write(name)
            console.write(kind)
            console.write(": [")

            for byte in bytes {
                console.write(byte == lineFeed ? UInt8(ascii: "|") : byte)
            }

            console.write("]\n")
        }
    }
#endif
