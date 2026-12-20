#if SELFTEST_SWIFT_APPS
    import Arch
    import Drivers
    import Support

    /// Joins boxes with pipes: bytes that go through many buffers, what a pipe refuses, and the end of either
    /// box, by a stop or a fault, while the other waits. The boxes check what they are told; the parent
    /// checks how each ended, and that all of them end. What they leave behind is checked with the rest of
    /// the round.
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
            case stopped
            case faulted

            func matches(_ ending: DomainEnd) -> Bool {
                switch (self, ending) {
                case (.exitedWell, .exited(status: 0)), (.stopped, .stopped), (.faulted, .faulted): true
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

        private static let microsecondsPerSecond: UInt64 = 1_000_000

        private static let lineStart: StaticString = "pipes: "
        private static let lateReason: StaticString = "a box at a pipe did not come to its wait or its end in time"
        private static let endingReason: StaticString = "a box at a pipe ended in another way than it should"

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
