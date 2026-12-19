#if GRAPHICS_DEMO
    import Arch
    import Compositor
    import Display
    import Drivers
    import GraphicsDemo
    import Screen
    import SomeGraphics
    import Support
    import someOS

    /// A focused boot with two producers, private sessions and a supervised display.
    enum LayerBoot {
        /// Check both normal exits and the first display's intentional fault.
        static func run(
            over gpu: consuming VirtioDomainDevice, watch: Bool, motion: Bool,
            keyboard: consuming VirtioDomainDevice? = nil, pointer: consuming PointerPort? = nil,
            restart: Bool = false, writingTo console: inout Drivers.Console
        ) -> Bool {
            let compositor = TypedDomain(name: LayerCompositor.name)
            let back = TypedDomain(name: PostcardClient.name)
            let front = TypedDomain(name: PostcardClient.name)
            let output = ConsoleChannel(name: compositor.name)
            let baseOutput = ConsoleChannel(name: back.name, sharingReadinessWith: output)
            let topOutput = ConsoleChannel(name: front.name, sharingReadinessWith: output)
            let copies = PageAccount(pageLimit: LayerCompositor.allowancePages)
            let base = PageAccount(pageLimit: 2 * PostcardClient.imagePages + 1)
            let top = PageAccount(pageLimit: PostcardClient.imagePages)
            let port = VirtioPort(gpu)
            let links = DomainServices.makeChannel(
                of: DisplayLink.self, capacity: DisplayLives.expectedCount,
                senderHeldBy: .kernel, receiverHeldBy: .kernel)
            let lives = DisplayLives(
                over: port, linkingOn: links.first, drainedWith: output, requiredMode: .demo, faultAfter: 1)
            let supervisor = Supervisor(TypedDomain(name: Display.name))
            supervisor.whenLetGo = { lives.end() }

            let recovered = DomainServices.makeChannel(
                of: Bool.self, capacity: 1, senderHeldBy: compositor.holder, receiverHeldBy: front.holder)
            let departed = DomainServices.makeChannel(
                of: Bool.self, capacity: 1, senderHeldBy: compositor.holder, receiverHeldBy: back.holder)
            let shown = DomainServices.makeChannel(
                of: Bool.self, capacity: 1, senderHeldBy: front.holder, receiverHeldBy: .kernel)
            let hold = DomainServices.makeChannel(
                of: Bool.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: front.holder)
            let screen = ScreenHold(shown: shown.second, hold: hold.first)
            Task { await screen.keep(for: .seconds(watch ? 30 : 1)) }

            let drivers: [InputLives]
            let seat: LayerGrant.Seat?
            let backEvents: Receiver<SceneEvent>?
            let frontEvents: Receiver<SceneEvent>?
            if keyboard != nil || pointer != nil {
                let reports = DomainServices.makeChannel(
                    of: SeatPacket.self, capacity: 32, senderHeldBy: .kernel, receiverHeldBy: .kernel)
                drivers = InputLives.start(consume keyboard, consume pointer, reports.first, restart: restart)
                let lower = DomainServices.makeChannel(
                    of: SceneEvent.self, capacity: 32, senderHeldBy: .kernel, receiverHeldBy: back.holder)
                let upper = DomainServices.makeChannel(
                    of: SceneEvent.self, capacity: 32, senderHeldBy: .kernel, receiverHeldBy: front.holder)
                seat = LayerGrant.Seat(reports.second, Pair(lower.first, upper.first))
                backEvents = consume lower.second
                frontEvents = consume upper.second
            } else {
                drivers = []
                seat = nil
                backEvents = nil
                frontEvents = nil
            }

            let first = start(back, .back, baseOutput, base, departed.second, motion, consume backEvents)
            let second = start(
                front, .front, topOutput, top, recovered.second, motion, consume frontEvents,
                consume shown.first, consume hold.second)
            let pulses = DomainServices.makeChannel(
                of: Bool.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: .kernel)
            let deadlines = DomainServices.makeChannel(
                of: UInt64.self, capacity: 1, senderHeldBy: compositor.holder, receiverHeldBy: .kernel)
            let timer = FrameTimer(requests: deadlines.second, pulses: pulses.first)
            Task { await timer.run() }

            let ports = LayerGrant.Ports(Pair(Pair(links.second, pulses.second), consume seat), Pair(first, second))
            introduce(ports, to: compositor, output, copies, recovered.first, departed.first, deadlines.first)
            supervisor.start(Display.self, grantingEachLife: lives.grant)

            ConsoleChannel.drain(
                [output, baseOutput, topOutput] + lives.consoles, into: &console,
                lineStart: TypedDomainDemonstration.lineStart)
            var inputQuiet = true
            for driver in drivers where !driver.finish() { inputQuiet = false }
            let backEnd = back.join()
            let frontEnd = front.join()
            let end = compositor.join()
            supervisor.join()
            screen.done.wait()
            timer.done.wait()

            for extra in lives.extraConsoles {
                extra.drain(into: &console, lineStart: TypedDomainDemonstration.lineStart)
            }

            console.writeDiagnostic("layers: peak arena bytes ")
            console.write(decimal: compositor.peakArenaBytes)
            console.write("\n")

            let endings = supervisor.recentEndings
            return inputQuiet && backEnd.isFinish && frontEnd.isFinish && end.isFinish && endings.count == 2
                && endings[0].isFaultInCode && endings[1].isFinish && lives.laterLivesStartedQuiet
                && lives.accounts.count == 2 && lives.accounts.allSatisfy { $0.pagesInUse == 0 }
                && copies.reservationsGranted == 2 && base.reservationsGranted == 3 && top.reservationsGranted == 1
                && copies.pagesInUse == 0 && base.pagesInUse == 0 && top.pagesInUse == 0 && port.isQuiet
        }

        private static func start(
            _ client: TypedDomain, _ owner: LayerID.Owner, _ console: ConsoleChannel, _ account: PageAccount,
            _ ready: consuming Receiver<Bool>, _ motion: Bool, _ events: consuming Receiver<SceneEvent>?,
            _ shown: consuming Sender<Bool>? = nil,
            _ hold: consuming Receiver<Bool>? = nil
        ) -> LayerRequest.Endpoint {
            let requests = DomainServices.makeChannel(
                of: LayerRequest.self, capacity: 1, senderHeldBy: client.holder, receiverHeldBy: .kernel)
            let replies = DomainServices.makeChannel(
                of: LayerRequest.Reply.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: client.holder)
            let now: (@Sendable () -> UInt64)?

            if motion {
                now = { Machine.readCounter() }
            } else {
                now = nil
            }

            client.start(
                PostcardClient.self,
                granting: PostcardGrant(
                    console: DomainServices.mintConsole(writingTo: console, heldBy: client.holder),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: client.holder),
                    owner: owner, requests: requests.first, replies: replies.second, ready: ready,
                    shown: consume shown, hold: consume hold, events: consume events, now: now))

            return Pair(requests.second, replies.first)
        }

        private static func introduce(
            _ ports: consuming LayerGrant.Ports, to server: TypedDomain, _ console: ConsoleChannel,
            _ account: PageAccount, _ recovered: consuming Sender<Bool>, _ departed: consuming Sender<Bool>,
            _ deadlines: consuming Sender<UInt64>
        ) {
            let channel = DomainServices.makeChannel(
                of: LayerGrant.Ports.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: server.holder)
            _ = channel.first.sendWithoutWaiting(ports)
            server.start(
                LayerCompositor.self,
                granting: LayerGrant(
                    console: DomainServices.mintConsole(writingTo: console, heldBy: server.holder),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: server.holder),
                    ports: channel.second, recovered: recovered, departed: departed,
                    deadlines: deadlines, frequency: Machine.counterFrequency, now: { Machine.readCounter() }))
        }
    }
#endif
