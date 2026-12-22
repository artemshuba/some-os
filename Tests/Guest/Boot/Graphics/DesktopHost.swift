#if DESKTOP_DEMO
    import Arch
    import Display
    import Screen
    import ShellSession
    import Support
    import Terminal
    import someOS

    /// Start discovery before allocating desktop surfaces. Replacement reuses the negotiated mode.
    final class DesktopDisplay {
        let lives: DisplayLives
        var rotating = false

        init(_ lives: DisplayLives) { self.lives = lives }

        func start() -> Supervisor {
            let display = Supervisor(TypedDomain(name: Display.name))
            display.whenLetGo = {
                if !self.rotating { self.lives.end() }
            }
            display.start(Display.self, grantingEachLife: lives.grant)
            return display
        }
    }

    /// A separate kernel thread handles shell operations and owns both client stop rights.
    /// No client holds a peer's channels or can select an executable outside the supplied grant.
    final class DesktopHost {
        /// What fits into one message of a text. The rest is dropped, and noted.
        private struct Capture: ByteSink {
            var bytes = ShellBytes()
            var overflow = false

            mutating func write(_ byte: UInt8) {
                if !bytes.append(byte) { overflow = true }
            }
        }

        private let control: Receiver<DesktopControl>
        private let operations: Receiver<ShellOperation>
        private let replies: Sender<ShellInput>
        private let rights: ShellRights
        private let info: BootInfo
        private let clients: [TypedDomain]
        private let budgets: [PageAccount]
        private let output: DesktopDisplay
        private var stopped = [false, false]
        private(set) var replaced = false
        private(set) var clean = true

        init(
            control: consuming Receiver<DesktopControl>, operations: consuming Receiver<ShellOperation>,
            replies: consuming Sender<ShellInput>, rights: ShellRights, info: BootInfo,
            clients: [TypedDomain], budgets: [PageAccount], output: DesktopDisplay
        ) {
            self.control = control
            self.operations = operations
            self.replies = replies
            self.rights = rights
            self.info = info
            self.clients = clients
            self.budgets = budgets
            self.output = output
        }

        func serve(_ initial: Supervisor) {
            var display = initial
            while true {
                if let operation = control.receiveWithoutWaiting() {
                    switch operation {
                    case .retire(let index, let stalled):
                        retire(index, stalled: stalled)
                    case .replaceDisplay:
                        guard !replaced else { continue }
                        output.rotating = true
                        display.stop()
                        display.join()
                        output.rotating = false
                        guard display.recentEndings.last?.isStop == true, output.lives.port.isQuiet else {
                            clean = false
                            output.lives.end()
                            break
                        }
                        display = output.start()
                        replaced = true
                    }
                } else if control.isAbandoned {
                    break
                } else if !operations.isAbandoned, let operation = operations.receiveWithoutWaiting() {
                    perform(operation)
                } else {
                    Scheduler.sleep(ticks: 1)
                }
            }

            for i in clients.indices where !stopped[i] {
                clean = false
                retire(i)
            }
            display.join()
            if display.recentEndings.last?.isFinish != true { clean = false }
        }

        private func retire(_ index: Int, stalled: Bool = false) {
            guard clients.indices.contains(index), !stopped[index] else { return }
            clients[index].stop()
            let end = clients[index].join()
            if !end.isStop && !end.isFinish { clean = false }
            // A normal client can have a final reply in the relay. Boot checks all accounts
            // after draining. A stalled painter has no reply and must return its page now.
            if stalled && (!end.isStop || budgets[index].pagesInUse != 0) { clean = false }
            stopped[index] = true
        }

        /// One request at a time. Leave a slot for its completion even if the client stops reading.
        private func perform(_ operation: ShellOperation) {
            let result: ShellResult

            switch operation {
            case .catalogEntry(let position):
                _ = replies.sendWithoutWaiting(.catalogEntry(rights.entry(at: position)))
                return
            case .summary where rights.summary:
                let fields = info.fields
                let isWhole =
                    fields.count + 2 <= ShellLimits.outbox && line(info.title)
                    && fields.allSatisfy { label, value in line(label + ": " + value) }
                if !isWhole { clean = false }
                result = .done
            case .launch(let request):
                switch rights.decision(on: request) {
                case .granted(let stages):
                    // A window grants no program that reads, so no second stage can be granted, and has no data
                    // disk to find another program on.
                    if stages.count == 1, case .shipped(let command) = stages[0].program {
                        result = launch(command, with: stages[0].words)
                    } else {
                        result = .refused
                    }
                case .refused(let reason, let stage?):
                    _ = replies.sendWithoutWaiting(.stageRefusal(reason, stage: stage))
                    return
                case .refused(let reason, nil):
                    result = reason
                }
            case .powerOff where rights.powerOff:
                // The terminal exits after forwarding completion. Retire the other client even
                // if it is blocked so the manager can drain Display and finish normally.
                retire(0)
                result = .done
            default:
                result = .refused
            }
            _ = replies.sendWithoutWaiting(.completion(result))
        }

        private func line(_ text: String) -> Bool {
            var bytes = ShellBytes()
            for byte in text.utf8 {
                guard bytes.append(byte) else { return false }
            }
            return bytes.append(10) && replies.sendWithoutWaiting(.bytes(bytes))
        }

        /// A terminal window takes one bounded reply, and gives a program no input. After it comes a line
        /// about an ending or a loss the user must know of.
        private func launch(_ command: ShellProgram, with words: BoxArguments) -> ShellResult {
            let channel = ConsoleChannel(name: command.name)
            let child = HardwareDomain.start(
                command.name, running: command.program, words: words, handing: [.console(channel)])
            var capture = Capture()
            channel.drain(into: &capture, lineStart: nil)
            let ending = child.join()
            let result = ShellResult(ending)
            _ = replies.sendWithoutWaiting(.bytes(capture.bytes))

            if !result.isExpected || capture.overflow {
                let written = capture.bytes
                var report = Capture()

                if written.count > 0, written[written.count - 1] != ConsoleChannel.lineFeed {
                    report.write("\n")
                }

                report.write(command.name)
                report.write(": ")

                if capture.overflow {
                    report.write("output cut, ")
                }

                ending.write(to: &report)
                _ = replies.sendWithoutWaiting(.bytes(report.bytes))
                _ = line("")
            }

            return result
        }
    }
#endif
