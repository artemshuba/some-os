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
            case .summary where rights.summary:
                let fields = info.fields
                guard fields.count + 2 <= ShellLimits.outbox, line(info.title) else {
                    _ = replies.sendWithoutWaiting(.completion(.failed))
                    return
                }
                for (label, value) in fields {
                    guard line(label + ": " + value) else {
                        _ = replies.sendWithoutWaiting(.completion(.failed))
                        return
                    }
                }
                result = .done
            case .launch(let request):
                switch rights.decision(on: request) {
                case .granted(let command, let words): result = launch(command.program, with: words)
                case .refused(let reason): result = reason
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

        /// A terminal window takes one bounded reply, and gives a program no input.
        private func launch(_ program: BundledProgram, with words: BoxArguments) -> ShellResult {
            let channel = ConsoleChannel(name: "foreground")
            let child = HardwareDomain.start(
                "foreground", running: program, words: words, handing: [.console(channel)])
            var capture = Capture()
            channel.drain(into: &capture, lineStart: nil)
            guard case .exited(status: 0) = child.join(), !capture.overflow,
                replies.sendWithoutWaiting(.bytes(capture.bytes))
            else { return .failed }
            return .done
        }
    }
#endif
