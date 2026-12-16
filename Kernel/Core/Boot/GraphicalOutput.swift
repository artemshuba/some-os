#if EFI_KERNEL
    import Compositor
    import Display
    import Drivers
    import Screen
    import Support
    import Terminal
    import someOS

    /// Connects the optional GPU to a single persistent terminal after device discovery.
    struct GraphicalOutput: ~Copyable {
        /// Burst capacity in packets, including command responses.
        private static let capacity = 128

        /// The negotiated mode and the sender for the same running terminal.
        let mode: ScreenMode
        let stream: Sender<TerminalPacket>

        /// Starts a supervised display. A missing or unsuitable scanout leaves serial usable.
        static func start(_ device: consuming VirtioDomainDevice?, serial: inout Drivers.Console) -> GraphicalOutput? {
            guard let device else { return nil }

            let compositor = TypedDomain(name: Compositor.name)
            let console = ConsoleChannel(name: Compositor.name)
            let links = DomainServices.makeChannel(
                of: DisplayLink.self, capacity: DisplayLives.expectedCount, senderHeldBy: .kernel,
                receiverHeldBy: compositor.holder)
            let lives = DisplayLives(
                over: VirtioPort(device), linkingOn: links.first,
                drainedWith: console, demonstration: false)
            let supervisor = Supervisor(TypedDomain(name: Display.name))
            supervisor.whenLetGo = { lives.end() }
            supervisor.start(Display.self, grantingEachLife: lives.grant)

            guard let mode = lives.waitForMode() else {
                compositor.endUnstarted(for: "display unavailable")
                serial.writeDiagnostic("display unavailable, serial only\n")
                return nil
            }

            guard let stream = connect(mode, compositor, console, links.second) else {
                serial.writeDiagnostic("terminal unavailable, serial only\n")
                return nil
            }

            serial.writeDiagnostic("display online ")
            serial.write(decimal: mode.width)
            serial.write("x")
            serial.write(decimal: mode.height)
            serial.write("\n")
            return GraphicalOutput(mode: mode, stream: stream)
        }

        /// The persistent compositor returns each presented surface. It has no screenshot hold.
        private static func connect(
            _ mode: ScreenMode, _ compositor: TypedDomain, _ console: ConsoleChannel,
            _ links: consuming Receiver<DisplayLink>
        ) -> Sender<TerminalPacket>? {
            let terminal = TypedDomain(name: Terminal.name)
            let ready = DomainServices.makeChannel(
                of: Bool.self, capacity: 1, senderHeldBy: terminal.holder, receiverHeldBy: .kernel)
            let input = DomainServices.makeChannel(
                of: TerminalPacket.self, capacity: capacity, senderHeldBy: .kernel, receiverHeldBy: terminal.holder)
            let surfaces = DomainServices.makeChannel(
                of: Surface.self, capacity: 1, senderHeldBy: terminal.holder, receiverHeldBy: compositor.holder)
            let shown = DomainServices.makeChannel(
                of: Surface.self, capacity: 1, senderHeldBy: compositor.holder, receiverHeldBy: terminal.holder)

            compositor.start(
                Compositor.self,
                granting: CompositorGrant(
                    console: DomainServices.mintConsole(writingTo: console, heldBy: compositor.holder),
                    surfaces: surfaces.second, shown: shown.first, displays: links))
            terminal.start(
                Terminal.self,
                granting: TerminalGrant(
                    mode: mode,
                    allowance: DomainServices.mintAllowance(
                        over: PageAccount(pageLimit: mode.pages), heldBy: terminal.holder),
                    ready: ready.first, input: input.second, surfaces: surfaces.first, shown: shown.second))
            // The attached frame alone is insufficient. A second contiguous run must fit.
            for _ in 0..<BootTicks.ticksPerSecond {
                if let allocated = ready.second.receiveWithoutWaiting() {
                    guard allocated else { return nil }
                    return input.first
                }
                Scheduler.sleep(ticks: 1)
            }
            return nil
        }
    }
#endif
