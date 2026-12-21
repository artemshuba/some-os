#if SELFTEST_SWIFT_APPS
    import Arch
    import Drivers
    import Support

    /// Joins boxes with pipes: bytes that go through many buffers, what a pipe refuses, and the end of either
    /// box, by a stop or a fault, while the other waits. The boxes check what they are told; the parent
    /// checks how each ended, and that all of them end. Then Swift programs at either end: `count` after
    /// another program, and one that prints without end and loses its reader. What they leave behind is
    /// checked with the rest of the round.
    ///
    /// - Context: The boot thread of the Swift applications test, in each of its rounds.
    enum PipeDemonstration {
        /// What a box does, the parts of `pipeend.c`.
        private enum Part: UInt64 {
            case sendAll = 0
            case receiveAll = 1
            case sendForever = 2
            case receiveToEnd = 3
            case hold = 4
            case check = 5
        }

        /// How a box is to end.
        private enum Ending {
            case exitedWell
            case exitedWithoutReader
            case stopped
            case faulted

            func matches(_ ending: DomainEnd) -> Bool {
                switch (self, ending) {
                case (.exitedWell, .exited(status: 0)), (.stopped, .stopped), (.faulted, .faulted),
                    (.exitedWithoutReader, .exited(status: TrapCall.readerGoneStatus)):
                    true

                default: false
                }
            }
        }

        /// What the parent does once one box waits at the pipe and the other holds the far end.
        private enum Act {
            case stopHolder
            case failHolder

            /// Stops the box that waits. The holder is stopped after it has ended.
            case stopWaiting
        }

        /// One way for a pipe to come to its end.
        private struct Scenario {
            let name: StaticString

            /// What the box that waits does: ``Part/sendForever`` or ``Part/receiveToEnd``.
            let waiting: Part
            let act: Act
            let waitingEnds: Ending
            let holderEnds: Ending
        }

        private static var scenarios: [Scenario] {
            [
                Scenario(
                    name: "writer stopped", waiting: .receiveToEnd, act: .stopHolder, waitingEnds: .exitedWell,
                    holderEnds: .stopped),
                Scenario(
                    name: "writer failed", waiting: .receiveToEnd, act: .failHolder, waitingEnds: .exitedWell,
                    holderEnds: .faulted),
                Scenario(
                    name: "reader stopped", waiting: .sendForever, act: .stopHolder, waitingEnds: .exitedWell,
                    holderEnds: .stopped),
                Scenario(
                    name: "reader failed", waiting: .sendForever, act: .failHolder, waitingEnds: .exitedWell,
                    holderEnds: .faulted),
                Scenario(
                    name: "waiting reader stopped", waiting: .receiveToEnd, act: .stopWaiting,
                    waitingEnds: .stopped, holderEnds: .stopped),
                Scenario(
                    name: "waiting writer stopped", waiting: .sendForever, act: .stopWaiting, waitingEnds: .stopped,
                    holderEnds: .stopped),
            ]
        }

        /// How often each scenario runs once more, without a line of its own. What even one run left behind
        /// would show in the round's check.
        private static let repeatCount = 15

        /// The ticks a box gets to come to its wait, or to its end. It needs a fraction of one.
        private static let waitTickLimit: UInt64 = 50

        /// How many lines `count` finds in the bytes `pipeend` sends: its `TRANSFER_SIZE` of 65536, one of them
        /// a line feed in every `PATTERN_PERIOD` of 251, with an unfinished line at the end.
        private static let transferLineCount = 263

        /// `version` prints one line.
        private static let versionLineCount = 1

        private static let microsecondsPerSecond: UInt64 = 1_000_000

        private static let lineStart: StaticString = "pipes: "
        private static let lateReason: StaticString = "a box at a pipe did not come to its wait or its end in time"
        private static let endingReason: StaticString = "a box at a pipe ended in another way than it should"
        private static let countReason: StaticString = "a program counted other lines than the pipe brought"

        static func run(writingTo console: inout Drivers.Console) {
            check(writingTo: &console)
            transfer(writingTo: &console)

            for scenario in scenarios {
                run(scenario, isTold: true, writingTo: &console)
            }

            for _ in 0..<repeatCount {
                for scenario in scenarios {
                    run(scenario, isTold: false, writingTo: &console)
                }
            }

            console.writeDiagnostic(lineStart)
            console.write("every end came out the same each time\n")

            count("version", expecting: versionLineCount, writingTo: &console) { end in
                HardwareDomain.start("version", running: .version, words: record(of: ["version"]), handing: [end])
            }

            count("sender", expecting: transferLineCount, writingTo: &console) { end in
                start(.sendAll, handing: [end])
            }

            loseReader(writingTo: &console)
            stopBeforeRoom(writingTo: &console)
        }

        /// Runs `count` at the reading end of a pipe, and at the other the box that `startWriter` starts with the
        /// end it gets. Compares the number, and says how long both took.
        private static func count(
            _ name: StaticString, expecting lineCount: Int, writingTo console: inout Drivers.Console,
            startWriter: (Capability) -> HardwareDomain
        ) {
            let pipe = BytePipe()
            let output = ConsoleChannel(name: "count")
            let start = Machine.readCounter()
            let counter = HardwareDomain.start(
                "count", running: .count, words: record(of: ["count"]),
                handing: [.console(output), nil, .pipeReader(pipe)])
            let writer = startWriter(.pipeWriter(pipe))
            let writerEnding = writer.join()
            let counterEnding = counter.join()
            let elapsed = Machine.readCounter() - start

            verify(writerEnding, is: .exitedWell, told: name, writingTo: &console)
            verify(counterEnding, is: .exitedWell, told: "its lines counted", writingTo: &console)

            guard output.takeReady() == Array("\(lineCount)\n".utf8) else {
                panic(countReason)
            }

            console.writeDiagnostic(lineStart)
            console.write("the count took ")
            console.write(decimal: elapsed * microsecondsPerSecond / Machine.counterFrequency)
            console.write(" us\n")
        }

        /// A Swift program prints without end while its reader never reads, then the reader is stopped. Only the
        /// runtime can end the program: its code never looks.
        private static func loseReader(writingTo console: inout Drivers.Console) {
            let pipe = BytePipe()
            let control = ConsoleInput()
            let printer = HardwareDomain.start(
                "reader", running: .reader, words: record(of: ["reader", "lines"]), handing: [.pipeWriter(pipe)])
            let holder = start(.hold, handing: [nil, .input(control), .pipeReader(pipe)])

            wait { printer.isWriting && control.isWanted }
            holder.stop()
            verify(end(of: printer), is: .exitedWithoutReader, told: "endless lines", writingTo: &console)
            verify(end(of: holder), is: .stopped, told: "its holder", writingTo: &console)
        }

        /// A writer waits with the pipe full and is stopped, and then the parent takes all the pipe holds, which
        /// wakes it to room. It must end without adding a byte: what it had not got in before the stop is not
        /// sent. `stopWaiting` leaves the pipe full until the writer has ended, so it cannot tell.
        private static func stopBeforeRoom(writingTo console: inout Drivers.Console) {
            let pipe = BytePipe()
            pipe.openReader()
            defer { pipe.closeReader() }

            let writer = start(.sendForever, handing: [.pipeWriter(pipe)])
            wait { writer.isWriting }
            writer.stop()

            let before = pipe.read(upTo: BytePipe.capacity, stoppingWhen: { false })
            verify(end(of: writer), is: .stopped, told: "writer stopped before room", writingTo: &console)
            let after = pipe.read(upTo: BytePipe.capacity, stoppingWhen: { false })

            guard before?.count == BytePipe.capacity, after?.isEmpty == true else {
                panic("a stopped writer added bytes after its stop")
            }
        }

        private static func record(of words: [String]) -> BoxArguments {
            InputDemonstration.record(of: words)
        }

        /// One box with both ends of one pipe.
        private static func check(writingTo console: inout Drivers.Console) {
            let pipe = BytePipe()
            let box = start(.check, handing: [.pipeWriter(pipe), nil, .pipeReader(pipe)])
            verify(end(of: box), is: .exitedWell, told: "calls", writingTo: &console)
        }

        /// 64 KiB from one box to another, and how long that took. The parent blocks until each has ended, so
        /// that no tick of its own rounds the time.
        private static func transfer(writingTo console: inout Drivers.Console) {
            let pipe = BytePipe()
            let start = Machine.readCounter()
            let receiver = self.start(.receiveAll, handing: [nil, nil, .pipeReader(pipe)])
            let sender = self.start(.sendAll, handing: [.pipeWriter(pipe)])
            let senderEnding = sender.join()
            let receiverEnding = receiver.join()
            let elapsed = Machine.readCounter() - start

            verify(senderEnding, is: .exitedWell, told: "sender", writingTo: &console)
            verify(receiverEnding, is: .exitedWell, told: "receiver", writingTo: &console)
            console.writeDiagnostic(lineStart)
            console.write("the transfer took ")
            console.write(decimal: elapsed * microsecondsPerSecond / Machine.counterFrequency)
            console.write(" us\n")
        }

        /// Starts both boxes, lets one wait at the pipe while the other holds the far end, and ends it.
        private static func run(_ scenario: Scenario, isTold: Bool, writingTo console: inout Drivers.Console) {
            let pipe = BytePipe()
            let control = ConsoleInput()
            let waitsToRead: Bool
            let waiting: HardwareDomain
            let holder: HardwareDomain

            if case .receiveToEnd = scenario.waiting {
                waitsToRead = true
                waiting = start(scenario.waiting, handing: [nil, nil, .pipeReader(pipe)])
                holder = start(.hold, handing: [.pipeWriter(pipe), .input(control)])
            } else {
                waitsToRead = false
                waiting = start(scenario.waiting, handing: [.pipeWriter(pipe)])
                holder = start(.hold, handing: [nil, .input(control), .pipeReader(pipe)])
            }

            wait {
                (waitsToRead ? waiting.isReading : waiting.isWriting) && control.isWanted
            }

            switch scenario.act {
            case .stopHolder: holder.stop()
            case .failHolder: _ = control.deliver([UInt8(ascii: "\n")])
            case .stopWaiting: waiting.stop()
            }

            let waitingEnding = end(of: waiting)

            if case .stopWaiting = scenario.act {
                holder.stop()
            }

            let holderEnding = end(of: holder)

            guard isTold else {
                guard scenario.waitingEnds.matches(waitingEnding), scenario.holderEnds.matches(holderEnding) else {
                    panic(endingReason)
                }

                return
            }

            verify(waitingEnding, is: scenario.waitingEnds, told: scenario.name, writingTo: &console)
            verify(holderEnding, is: scenario.holderEnds, told: "its holder", writingTo: &console)
        }

        private static func start(_ part: Part, handing capabilities: [Capability?]) -> HardwareDomain {
            HardwareDomain.start("pipeend", running: .pipeend, argument: part.rawValue, handing: capabilities)
        }

        /// Waits for `box` to leave the CPU for good, so that one that never does fails the test at once.
        private static func end(of box: HardwareDomain) -> DomainEnd {
            wait { box.endTick != nil }
            return box.join()
        }

        /// Sleeps until `isOver`. A loop that only gave way would keep the kernel lock, which a box on another
        /// core needs for its calls.
        private static func wait(until isOver: () -> Bool) {
            let start = InterruptPath.tickCount

            while !isOver() {
                guard InterruptPath.tickCount &- start < waitTickLimit else {
                    panic(lateReason)
                }

                Scheduler.sleep(ticks: 1)
            }
        }

        /// Says how a box ended, and stops the test when that is not as `expected`.
        private static func verify(
            _ ending: DomainEnd, is expected: Ending, told name: StaticString,
            writingTo console: inout Drivers.Console
        ) {
            console.writeDiagnostic(lineStart)
            console.write(name)
            console.write(": ")
            ending.write(to: &console)

            // The boot test matches a prefix. Delimit the status so 10 cannot pass for 1.
            console.write(".\n")

            guard expected.matches(ending) else {
                panic(endingReason)
            }
        }
    }
#endif
