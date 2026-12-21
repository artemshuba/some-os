#if SELFTEST_SWIFT_APPS
    import Arch
    import Drivers
    import Support
    import someOS

    /// Runs the bundled Swift programs in boxes and compares every byte they write: with a console,
    /// without one, and stopped while they wait for room in one; with a heap, until its memory runs out,
    /// and after a wrong `free`. What `identity` prints of the system goes to the boot log, which the
    /// boot test compares with the system's source. The whole round runs twice. The second must go as the first did, after
    /// its failures, and leave the kernel holding what it held before.
    ///
    /// - Context: The boot thread of the Swift applications test, after the demonstrations.
    struct ApplicationsDemonstration {
        /// The bytes of a console, kept to be compared.
        private struct CollectedOutput: ByteSink {
            var bytes: [UInt8] = []

            mutating func write(_ byte: UInt8) {
                bytes.append(byte)
            }
        }

        private static let lineStart: StaticString = "apps: round "
        private static let sameBytes: StaticString = ", every byte as expected"
        private static let otherBytes: StaticString = ", its console got other bytes"
        private static let nothingKeptLine: StaticString = "apps: both rounds left nothing behind\n"
        private static let keptReason: StaticString = "Swift programs kept pages, heap, stacks, slots or identifiers"
        private static let neverWaitedReason: StaticString = "a Swift program never waited for room in its console"
        private static let sampleSizeReason: StaticString = "the Swift output sample exceeds channel capacity"

        /// What ends a line a program prints.
        private static let lineFeed = UInt8(ascii: "\n")

        /// How many numbers `longline` prints, from 0: `LongLine.numberCount`.
        private static let longLineNumberCount = 600

        /// What `statistics` prints.
        private static let statisticsText: StaticString = "Count: 1000, sum: 500500\n"

        /// What `objects` prints. The last number is of the objects whose storage changed under them.
        private static let objectsText: StaticString = "Objects: 2000 made, 16 kept, 2000 ended, 0 damaged\n"

        /// What `exhaustion` and `doublefree` print before they are stopped.
        private static let exhaustionText: StaticString = "filling\n"
        private static let doubleFreeText: StaticString = "value 7\n"

        /// What `copies` prints: the sums before and after the change, then the greetings, which it
        /// repeats `Copies.greetingCount` times, without and with an ending.
        private static let copiesSums: StaticString = "5050 6050\n"
        private static let copiesGreeting: StaticString = "Привет, Swift! "
        private static let copiesGreetingCount = 80
        private static let copiesEnding: StaticString = "Ещё!\n"

        /// How many bytes a console channel takes while nobody reads it: `ConsoleChannel.capacity`.
        private static let channelCapacity = 256

        /// The ticks a program gets to fill its console. It needs a fraction of one.
        private static let fillTickLimit = 50

        /// Which round this is, from 1: each of its lines says so.
        private let round: Int

        /// Runs both rounds and writes how each program ended.
        static func run(writingTo console: inout Drivers.Console) {
            // The heap keeps the regions the first round makes it take.
            ApplicationsDemonstration(round: 1).runPrograms(writingTo: &console)
            let before = KernelHoldings.now
            let identifiersBefore = KernelHeap.boxIdentifiersInUse
            ApplicationsDemonstration(round: 2).runPrograms(writingTo: &console)

            guard KernelHoldings.now == before, KernelHeap.boxIdentifiersInUse == identifiersBefore else {
                panic(keptReason)
            }

            console.writeDiagnostic(nothingKeptLine)
        }

        /// What `longline` prints.
        private static func longLine() -> CollectedOutput {
            var output = CollectedOutput()

            for number in 0..<longLineNumberCount {
                output.write(decimal: number)
                output.write(",")
            }

            return output
        }

        /// `output` with the line feed the reader adds to a line its writer left open.
        private static func terminated(_ output: CollectedOutput) -> CollectedOutput {
            var output = output
            output.write("\n")

            return output
        }

        /// What `copies` prints.
        private static func copiesLines() -> CollectedOutput {
            var output = CollectedOutput()
            output.write(copiesSums)
            for _ in 0..<copiesGreetingCount { output.write(copiesGreeting) }
            output.write("\n")
            for _ in 0..<copiesGreetingCount { output.write(copiesGreeting) }
            output.write(copiesEnding)

            return output
        }

        /// `text` as a console gets it.
        private static func output(of text: StaticString) -> CollectedOutput {
            var output = CollectedOutput()
            output.write(text)

            return output
        }

        /// The identity and the line feed the application itself must write.
        private static func versionLine() -> CollectedOutput {
            var expected = CollectedOutput()
            expected.write(SystemIdentity.name)
            expected.write(" ")
            expected.write(SystemIdentity.version)
            expected.write("\n")

            return expected
        }

        /// Runs each program in every way, with `version` before and after the rest.
        private func runPrograms(writingTo console: inout Drivers.Console) {
            printOnOneChannel(writingTo: &console)
            printAndRead(
                "longline", running: .longline, expecting: Self.terminated(Self.longLine()), writingTo: &console)

            // With nothing at handle 1, each is refused at another place: at its line feed, at its exit
            // and at its full buffer.
            runWithoutConsole("version", running: .version, writingTo: &console)
            runWithoutConsole("printer", running: .printer, writingTo: &console)
            runWithoutConsole("longline", running: .longline, writingTo: &console)

            stopWhileWaiting("longline", running: .longline, expecting: Self.longLine(), writingTo: &console)
            runWithHeap(writingTo: &console)
            ArgumentsDemonstration.run(writingTo: &console)
            InputDemonstration.run(writingTo: &console)
            PipeDemonstration.run(writingTo: &console)
            StagedImageDemonstration.run(writingTo: &console)
            printAndEcho("identity", running: .identity, writingTo: &console)
            printAndRead(
                "version, after the rest", running: .version, expecting: Self.versionLine(), writingTo: &console)
        }

        /// Runs the programs that allocate: what they compute, then each way their memory can end them,
        /// and one that works after all of that.
        private func runWithHeap(writingTo console: inout Drivers.Console) {
            let statistics = Self.output(of: Self.statisticsText)

            printAndRead("statistics", running: .statistics, expecting: statistics, writingTo: &console)
            printAndRead(
                "objects", running: .objects, expecting: Self.output(of: Self.objectsText), writingTo: &console)
            printAndRead("copies", running: .copies, expecting: Self.copiesLines(), writingTo: &console)

            runToFault("exhaustion", running: .exhaustion, expecting: Self.exhaustionText, writingTo: &console)
            runToFault("doublefree", running: .doublefree, expecting: Self.doubleFreeText, writingTo: &console)
            stopWhileWaiting("copies", running: .copies, expecting: Self.copiesLines(), writingTo: &console)
            printAndRead(
                "statistics, after the rest", running: .statistics, expecting: statistics, writingTo: &console)
        }

        // MARK: - With a console

        /// Runs `program` while its parent reads, which must get the bytes of `expected`.
        private func printAndRead(
            _ name: StaticString,
            running program: BundledProgram,
            expecting expected: CollectedOutput,
            writingTo console: inout Drivers.Console
        ) {
            let channel = ConsoleChannel(name: name)
            let box = HardwareDomain.start(name, running: program, handing: [.console(channel)])
            var output = CollectedOutput()
            channel.drain(into: &output, lineStart: nil)

            let ending = box.join()
            writeLineStart(for: name, to: &console)
            console.write(": ")
            ending.write(to: &console)
            console.write(output.bytes == expected.bytes ? Self.sameBytes : Self.otherBytes)
            writeHeapPages(of: box, to: &console)
        }

        /// Runs `program` while its parent reads, and writes each line it printed between brackets, for
        /// the boot test to compare. The kernel knows nothing of what the lines should be.
        private func printAndEcho(
            _ name: StaticString, running program: BundledProgram, writingTo console: inout Drivers.Console
        ) {
            let channel = ConsoleChannel(name: name)
            let box = HardwareDomain.start(name, running: program, handing: [.console(channel)])
            var output = CollectedOutput()
            channel.drain(into: &output, lineStart: nil)
            let ending = box.join()

            // The reader ends the last line at close, so every line ends with its line feed.
            var isLineOpen = false
            for byte in output.bytes {
                if !isLineOpen {
                    writeLineStart(for: name, to: &console)
                    console.write(" printed [")
                    isLineOpen = true
                }

                if byte == Self.lineFeed {
                    console.write("]\n")
                    isLineOpen = false
                } else {
                    console.write(byte)
                }
            }

            writeLineStart(for: name, to: &console)
            console.write(": ")
            ending.write(to: &console)
            writeHeapPages(of: box, to: &console)
        }

        /// The reader adds a missing final line feed only at close. Between launches we can see both
        /// a missing line feed from `version` and an extra one from `printer`.
        private func printOnOneChannel(writingTo console: inout Drivers.Console) {
            let channel = ConsoleChannel(name: "printer")
            let banner = Self.versionLine()
            var expected = CollectedOutput()
            var output = CollectedOutput()

            expected.write("text 42 -7 true tail;")
            expected.write("text 42 -7 true tail;")

            // All three programs must fit before the reader starts.
            guard banner.bytes.count + expected.bytes.count <= Self.channelCapacity else {
                panic(Self.sampleSizeReason)
            }

            channel.openWriter()
            let version = HardwareDomain.start("version", running: .version, handing: [.console(channel)]).join()
            let first = HardwareDomain.start("printer", running: .printer, handing: [.console(channel)]).join()
            let second = HardwareDomain.start("printer", running: .printer, handing: [.console(channel)]).join()
            channel.closeWriter()
            channel.drain(into: &output, lineStart: nil)

            expected.write("\n")
            let didMatch = output.bytes.dropFirst(banner.bytes.count).elementsEqual(expected.bytes)
            report("version", endedAs: version, didMatch: output.bytes.starts(with: banner.bytes), to: &console)
            report("printer, first", endedAs: first, didMatch: didMatch, to: &console)
            report("printer, second", endedAs: second, didMatch: didMatch, to: &console)
        }

        // MARK: - Without one, or stopped

        /// Runs `program` with no capability at all: its output is refused.
        private func runWithoutConsole(
            _ name: StaticString, running program: BundledProgram, writingTo console: inout Drivers.Console
        ) {
            let ending = HardwareDomain.start(name, running: program, handing: []).join()
            writeLineStart(for: name, to: &console)
            console.write(" without a console: ")
            ending.write(to: &console)

            // The boot test matches a prefix. Delimit the status so 10 cannot pass for 1.
            console.write(".\n")
        }

        /// Runs `program`, which writes the line `text` and then is stopped for what it does with its
        /// memory. How often it was refused pages tells memory that ran out from any other failed check.
        private func runToFault(
            _ name: StaticString,
            running program: BundledProgram,
            expecting text: StaticString,
            writingTo console: inout Drivers.Console
        ) {
            let channel = ConsoleChannel(name: name)
            let box = HardwareDomain.start(name, running: program, handing: [.console(channel)])
            var output = CollectedOutput()
            channel.drain(into: &output, lineStart: nil)

            let ending = box.join()
            writeLineStart(for: name, to: &console)
            console.write(output.bytes == Self.output(of: text).bytes ? ": every" : ": not every")
            console.write(" byte as expected, refused memory: ")
            console.write(decimal: box.heapRefusalCount)
            console.write(", ")
            ending.write(to: &console)
            writeHeapPages(of: box, to: &console)
        }

        /// Stops `program` once it waits for room in a channel nobody reads, with whatever it has
        /// allocated. What the channel took of `expected` stays readable, what the program still held is
        /// lost, and its writer closes, so the drain ends.
        private func stopWhileWaiting(
            _ name: StaticString,
            running program: BundledProgram,
            expecting expected: CollectedOutput,
            writingTo console: inout Drivers.Console
        ) {
            let channel = ConsoleChannel(name: name)
            let box = HardwareDomain.start(name, running: program, handing: [.console(channel)])
            var ticksLeft = Self.fillTickLimit

            while !box.isWriting {
                guard ticksLeft > 0 else {
                    panic(Self.neverWaitedReason)
                }

                ticksLeft -= 1
                Scheduler.sleep(ticks: 1)
            }

            box.stop()
            let ending = box.join()
            var output = CollectedOutput()
            channel.drain(into: &output, lineStart: nil)

            var taken = CollectedOutput(bytes: Array(expected.bytes.prefix(Self.channelCapacity)))
            taken.write("\n")
            writeLineStart(for: name, to: &console)
            console.write(", stopped while it waited: ")
            ending.write(to: &console)
            console.write(output.bytes == taken.bytes ? Self.sameBytes : Self.otherBytes)
            writeHeapPages(of: box, to: &console)
        }

        // MARK: - Reporting

        /// Writes one program's line: how it ended, and whether its console got the bytes it should have.
        private func report(
            _ name: StaticString, endedAs ending: DomainEnd, didMatch: Bool, to console: inout Drivers.Console
        ) {
            writeLineStart(for: name, to: &console)
            console.write(": ")
            ending.write(to: &console)
            console.write(didMatch ? Self.sameBytes : Self.otherBytes)
            console.write("\n")
        }

        /// Ends a line with the pages the heap of `box` took, when it took any.
        private func writeHeapPages(of box: HardwareDomain, to console: inout Drivers.Console) {
            if box.heapPageCount > 0 {
                console.write(", heap pages: ")
                console.write(decimal: box.heapPageCount)
            }

            console.write("\n")
        }

        /// Starts a line on `console` with the round and the name of what ran.
        private func writeLineStart(for name: StaticString, to console: inout Drivers.Console) {
            console.writeDiagnostic(Self.lineStart)
            console.write(decimal: round)
            console.write(": ")
            console.write(name)
        }
    }
#endif
