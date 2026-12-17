#if SELFTEST_SWIFT_APPS
    import Arch
    import Drivers
    import Support
    import someOS

    /// Runs the bundled Swift programs in boxes and compares every byte they write: with a console,
    /// without one, and stopped while they wait for room in one. The whole round runs twice. The second
    /// must go as the first did, after its failures, and leave the kernel holding what it held before.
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
        private static let nothingKeptLine: StaticString = "apps: both rounds left nothing behind\n"
        private static let keptReason: StaticString = "Swift programs kept pages, heap, stacks, slots or identifiers"
        private static let neverWaitedReason: StaticString = "a Swift program never waited for room in its console"
        private static let sampleSizeReason: StaticString = "the Swift output sample exceeds channel capacity"

        /// How many numbers `longline` prints, from 0: `LongLine.numberCount`.
        private static let longLineNumberCount = 600

        /// How many bytes a console channel takes while nobody reads it: `ConsoleChannel.capacity`.
        private static let channelCapacity = 256

        /// The ticks `longline` gets to fill its console. It needs a fraction of one.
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
            printLongLine(writingTo: &console)

            // With nothing at handle 1, each is refused at another place: at its line feed, at its exit
            // and at its full buffer.
            runWithoutConsole("version", running: .version, writingTo: &console)
            runWithoutConsole("printer", running: .printer, writingTo: &console)
            runWithoutConsole("longline", running: .longline, writingTo: &console)

            stopWhileWaiting(writingTo: &console)
            printVersionAfterStop(writingTo: &console)
        }

        // MARK: - With a console

        /// Checks that a fresh launch still works after the refused writes and stop.
        private func printVersionAfterStop(writingTo console: inout Drivers.Console) {
            let channel = ConsoleChannel(name: "version")
            let box = HardwareDomain.start("version", running: .version, handing: [.console(channel)])
            var output = CollectedOutput()
            channel.drain(into: &output, lineStart: nil)
            report(
                "version, after the rest", endedAs: box.join(), didMatch: output.bytes == Self.versionLine().bytes,
                to: &console)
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

        /// Runs `longline`, which fills its channel several times over, while its parent reads.
        private func printLongLine(writingTo console: inout Drivers.Console) {
            let channel = ConsoleChannel(name: "longline")
            let box = HardwareDomain.start("longline", running: .longline, handing: [.console(channel)])
            var output = CollectedOutput()
            channel.drain(into: &output, lineStart: nil)

            var expected = Self.longLine()
            expected.write("\n")
            report("longline", endedAs: box.join(), didMatch: output.bytes == expected.bytes, to: &console)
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

        /// Stops `longline` once it waits for room in a channel nobody reads. What the channel took stays
        /// readable, what the program still held is lost, and its writer closes, so the drain ends.
        private func stopWhileWaiting(writingTo console: inout Drivers.Console) {
            let channel = ConsoleChannel(name: "longline")
            let box = HardwareDomain.start("longline", running: .longline, handing: [.console(channel)])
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

            var expected = CollectedOutput(bytes: Array(Self.longLine().bytes.prefix(Self.channelCapacity)))
            expected.write("\n")
            report(
                "longline, stopped while it waited", endedAs: ending, didMatch: output.bytes == expected.bytes,
                to: &console)
        }

        // MARK: - Reporting

        /// Writes one program's line: how it ended, and whether its console got the bytes it should have.
        private func report(
            _ name: StaticString, endedAs ending: DomainEnd, didMatch: Bool, to console: inout Drivers.Console
        ) {
            writeLineStart(for: name, to: &console)
            console.write(": ")
            ending.write(to: &console)
            console.write(didMatch ? ", every byte as expected\n" : ", its console got other bytes\n")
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
