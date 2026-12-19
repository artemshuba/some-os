#if DESKTOP_DEMO
    import Arch
    import Compositor
    import Drivers
    import GraphicsDemo
    import Screen
    import Shell
    import ShellSession
    import Support
    import Terminal
    import someOS

    /// Direct workspace profile. Boot only introduces channels and manages resource lifetimes.
    enum DesktopBoot {
        static func run(
            over gpu: consuming VirtioDomainDevice, keyboard: consuming VirtioDomainDevice?,
            pointer: consuming PointerPort?, cores: Int, memoryMiB: UInt64, testing: Bool,
            writingTo console: inout Drivers.Console
        ) -> Bool {
            guard let port = try? VirtioPort(opening: gpu) else {
                console.writeDiagnostic("desktop: display setup failed\n")
                return false
            }
            let output = ConsoleChannel(name: WindowServer.name)
            let links = DomainServices.makeChannel(
                of: DisplayLink.self, capacity: 2, senderHeldBy: .kernel, receiverHeldBy: .kernel)
            let lives = DisplayLives(
                over: port, linkingOn: links.first, drainedWith: output, trackAccounts: true)
            let driver = DesktopDisplay(lives)
            let initial = driver.start()
            guard let mode = lives.waitForMode() else {
                initial.stop()
                initial.join()
                output.closeUnused()
                console.writeDiagnostic("desktop: display unavailable\n")
                return lives.port.isQuiet && lives.accounts.allSatisfy { $0.pagesInUse == 0 }
            }

            let server = TypedDomain(name: WindowServer.name)
            let root = TypedDomain(name: Wallpaper.name)
            let shell = TypedDomain(name: Shell.name)
            let back = TypedDomain(name: "system")
            let front = TypedDomain(name: "terminal")
            let lower = ConsoleChannel(name: back.name, sharingReadinessWith: output)
            let upper = ConsoleChannel(name: front.name, sharingReadinessWith: output)
            let reports = DomainServices.makeChannel(
                of: SeatPacket.self, capacity: 32, senderHeldBy: .kernel, receiverHeldBy: .kernel)
            let info = BootInfo(
                cores: cores, memoryMiB: memoryMiB, mode: mode, keyboard: keyboard == nil ? .absent : .ready)
            let inputs = InputLives.start(
                consume keyboard, consume pointer, reports.first, restart: false, screen: mode)
            let pulses = DomainServices.makeChannel(
                of: Bool.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: .kernel)
            let deadlines = DomainServices.makeChannel(
                of: UInt64.self, capacity: 1, senderHeldBy: server.holder, receiverHeldBy: .kernel)
            let timer = FrameTimer(requests: deadlines.second, pulses: pulses.first)
            Task { await timer.run() }

            let wallpaper = DomainServices.makeChannel(
                of: Surface.self, capacity: 1, senderHeldBy: root.holder, receiverHeldBy: server.holder)
            let paper = PageAccount(pageLimit: mode.pages)
            let allowance = DomainServices.mintAllowance(over: paper, heldBy: root.holder)
            root.start(Wallpaper.self, granting: Pair(mode, Pair(allowance, wallpaper.first)))

            let control = DomainServices.makeChannel(
                of: DesktopControl.self, capacity: 4, senderHeldBy: server.holder, receiverHeldBy: .kernel)
            let operations = DomainServices.makeChannel(
                of: ShellOperation.self, capacity: 1, senderHeldBy: front.holder, receiverHeldBy: .kernel)
            let results = DomainServices.makeChannel(
                of: ShellInput.self, capacity: ShellLimits.outbox, senderHeldBy: .kernel,
                receiverHeldBy: front.holder)
            let budgets = [
                PageAccount(pageLimit: 2 * mode.pages), PageAccount(pageLimit: 2 * mode.pages),
            ]
            let host = DesktopHost(
                control: control.second, operations: operations.second, replies: results.first,
                rights: .interactive, info: info, clients: [back, front], budgets: budgets, output: driver)
            let worker = Scheduler.spawn("desktop host") { host.serve(initial) }

            let commands = startShell(shell, front, Pair(operations.first, results.second))
            let first = client(back, server, lower, budgets[0], mode, memoryMiB, nil)
            let second = client(front, server, upper, budgets[1], mode, memoryMiB, consume commands)
            let ports = DesktopGrant.Ports(
                Pair(Pair(links.second, pulses.second), reports.second), Pair(first.second, second.second))
            let intro = DomainServices.makeChannel(
                of: DesktopGrant.Ports.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: server.holder)
            _ = intro.first.sendWithoutWaiting(ports)
            server.start(
                WindowServer.self,
                granting: DesktopGrant(
                    console: DomainServices.mintConsole(writingTo: output, heldBy: server.holder),
                    mode: mode, ports: intro.second, root: wallpaper.second, requests: Pair(first.first, second.first),
                    control: control.first, deadlines: deadlines.first, frequency: Machine.counterFrequency,
                    now: { Machine.readCounter() }, testing: testing))

            ConsoleChannel.drain(
                [output, lower, upper] + lives.consoles, into: &console, lineStart: TypedDomainDemonstration.lineStart)
            let end = server.join()
            worker.join()
            timer.done.wait()
            var quiet = true
            for input in inputs where !input.finish() { quiet = false }
            let background = root.join()
            let interpreter = shell.join()
            for extra in lives.extraConsoles {
                extra.drain(into: &console, lineStart: TypedDomainDemonstration.lineStart)
            }
            console.writeDiagnostic("desktop: peak arena bytes ")
            console.write(decimal: server.peakArenaBytes)
            console.write("\n")
            return end.isFinish && background.isFinish && interpreter.isFinish && host.clean && quiet
                && host.replaced == testing && lives.port.isQuiet && lives.laterLivesStartedQuiet
                && lives.accounts.count == (testing ? 2 : 1) && lives.accounts.allSatisfy { $0.pagesInUse == 0 }
                && paper.pagesInUse == 0 && budgets.allSatisfy { $0.pagesInUse == 0 }
        }

        private static func startShell(
            _ shell: TypedDomain, _ front: TypedDomain, _ effects: consuming CommandPort.Effects
        ) -> CommandPort {
            let inbox = DomainServices.makeChannel(
                of: ShellInput.self, capacity: ShellLimits.inbox, senderHeldBy: front.holder,
                receiverHeldBy: shell.holder)
            let outbox = DomainServices.makeChannel(
                of: ShellOutput.self, capacity: ShellLimits.outbox, senderHeldBy: shell.holder,
                receiverHeldBy: front.holder)
            shell.start(Shell.self, granting: ShellGrant(input: inbox.second, output: outbox.first))
            return CommandPort(shell: Pair(inbox.first, outbox.second), effects: effects)
        }

        private static func client(
            _ client: TypedDomain, _ server: TypedDomain, _ log: ConsoleChannel, _ pages: PageAccount,
            _ mode: ScreenMode, _ memory: UInt64, _ commands: consuming CommandPort?
        ) -> WindowPaint.Server {
            let requests = DomainServices.makeChannel(
                of: WindowPaint.self, capacity: 1, senderHeldBy: server.holder, receiverHeldBy: client.holder)
            let replies = DomainServices.makeChannel(
                of: WindowPaint.Reply.self, capacity: 1, senderHeldBy: client.holder, receiverHeldBy: .kernel)
            client.start(
                WindowClient.self,
                granting: WindowClientGrant(
                    console: DomainServices.mintConsole(writingTo: log, heldBy: client.holder),
                    allowance: DomainServices.mintAllowance(over: pages, heldBy: client.holder),
                    port: Pair(requests.second, replies.first), mode: mode, memoryMiB: memory,
                    commands: consume commands))
            return Pair(requests.first, replies.second)
        }
    }
#endif
