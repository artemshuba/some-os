#if DESKTOP_DEMO
    import Arch
    import Display
    import Screen
    import ShellSession
    import Support
    import someOS

    /// A separate kernel thread drains bounded launch requests and owns both client stop rights.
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
        private let launches: Receiver<UInt64>
        private let replies: Sender<ShellOutput>
        private let program: BundledProgram
        private let clients: [TypedDomain]
        private let budgets: [PageAccount]
        private let lives: DisplayLives
        private var stopped = [false, false]
        private var rotating = false
        private(set) var replaced = false
        private(set) var clean = true

        init(
            control: consuming Receiver<DesktopControl>, launches: consuming Receiver<UInt64>,
            replies: consuming Sender<ShellOutput>, program: BundledProgram, clients: [TypedDomain],
            budgets: [PageAccount], lives: DisplayLives
        ) {
            self.control = control
            self.launches = launches
            self.replies = replies
            self.program = program
            self.clients = clients
            self.budgets = budgets
            self.lives = lives
        }

        func serve() {
            var display = startDisplay()
            while true {
                if let operation = control.receiveWithoutWaiting() {
                    switch operation {
                    case .retire(let index, let stalled):
                        retire(index, stalled: stalled)
                    case .replaceDisplay:
                        guard !replaced else { continue }
                        rotating = true
                        display.stop()
                        display.join()
                        rotating = false
                        guard display.recentEndings.last?.isStop == true, lives.port.isQuiet else {
                            clean = false
                            lives.end()
                            break
                        }
                        display = startDisplay()
                        replaced = true
                    }
                } else if control.isAbandoned {
                    break
                } else if !launches.isAbandoned, let id = launches.receiveWithoutWaiting() {
                    _ = replies.sendWithoutWaiting(launch(id))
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

        private func startDisplay() -> Supervisor {
            let display = Supervisor(TypedDomain(name: Display.name))
            display.whenLetGo = {
                if !self.rotating { self.lives.end() }
            }
            display.start(Display.self, grantingEachLife: lives.grant)
            return display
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

        private func launch(_ id: UInt64) -> ShellOutput {
            guard id == program.rawValue else { return .lineBreak }
            let channel = ConsoleChannel(name: "foreground")
            let child = HardwareDomain.start("foreground", running: program, handing: [.console(channel)])
            var capture = Capture()
            channel.drain(into: &capture, lineStart: nil)
            guard case .exited(status: 0) = child.join(), !capture.overflow else { return .lineBreak }
            return .text(capture.bytes)
        }
    }
#endif
