#if GRAPHICS_DEMO
    import Arch
    import Compositor
    import Display
    import Drivers
    import GraphicsDemo
    import Screen
    import Support
    import someOS

    /// A focused direct boot with an optional display restart and no persistent disk client.
    enum GraphicsBoot {
        /// Reports a clean shutdown only after every participant has released its resources.
        static func run(
            over gpu: consuming VirtioDomainDevice?, keyboard: consuming VirtioDomainDevice?,
            pointer: consuming PointerPort?, cores: Int, memoryMiB: UInt64,
            writingTo console: inout Drivers.Console
        ) {
            let slots = DomainRegistry.openSlotCount
            let pages = KernelHeap.bufferPagesInUse

            guard let gpu else {
                console.writeDiagnostic("graphics: no GPU\n")
                return
            }

            let arguments = readDeviceTree().bootArguments
            #if DESKTOP_DEMO
                let released = DesktopBoot.run(
                    over: gpu, keyboard: consume keyboard, pointer: consume pointer, cores: cores,
                    memoryMiB: memoryMiB, testing: arguments?.isString("graphics=desktop-check") == true,
                    writingTo: &console)
            #else
                let watchLayers = arguments?.isString("graphics=watch-layers") == true
                let released: Bool

                let motion = watchLayers || arguments?.isString("graphics=motion") == true

                let restart = arguments?.isString("graphics=pointer-restart") == true
                if restart || arguments?.isString("graphics=pointer") == true {
                    released = LayerBoot.run(
                        over: gpu, watch: false, motion: true, keyboard: consume keyboard, pointer: consume pointer,
                        restart: restart, writingTo: &console)
                } else if motion || arguments?.isString("graphics=layers") == true {
                    released = LayerBoot.run(over: gpu, watch: watchLayers, motion: motion, writingTo: &console)
                } else {
                    released = present(over: gpu, writingTo: &console)
                }
            #endif

            if released && DomainRegistry.everyLineIsAtRest && KernelHeap.bufferPagesInUse == pages
                && DomainRegistry.openSlotCount == slots
            {
                console.writeDiagnostic("graphics: port quiet, quotas, slots and pages returned\n")
            }
        }

        private static func present(over gpu: consuming VirtioDomainDevice, writingTo console: inout Drivers.Console)
            -> Bool
        {
            let arguments = readDeviceTree().bootArguments
            let watch = arguments?.isString("graphics=watch") == true
            let short = arguments?.isString("graphics=quota") == true
            let interrupt = arguments?.isString("graphics=closed") == true
            let client = TypedDomain(name: GraphicsDemo.name)
            let compositor = TypedDomain(name: Compositor.name)
            let display = TypedDomain(name: Display.name)
            let output = ConsoleChannel(name: client.name)
            let compositorOutput = ConsoleChannel(name: compositor.name, sharingReadinessWith: output)
            let displayOutput = ConsoleChannel(name: display.name, sharingReadinessWith: output)
            let account = PageAccount(pageLimit: Screen.framePages - (short ? 1 : 0))
            let backing = PageAccount(pageLimit: Display.allowancePages)
            let port = VirtioPort(gpu)

            let surfaces = DomainServices.makeChannel(
                of: Surface.self, capacity: 1, senderHeldBy: client.holder, receiverHeldBy: compositor.holder)
            let shown = DomainServices.makeChannel(
                of: Surface.self, capacity: 1, senderHeldBy: compositor.holder, receiverHeldBy: client.holder)
            let links = DomainServices.makeChannel(
                of: DisplayLink.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: compositor.holder)
            let screen = startCompositor(
                compositor, compositorOutput, surfaces.second, shown.first, links.second, interrupt: interrupt)
            Task { await screen.keep(for: .seconds(watch ? 30 : 1)) }

            startDisplay(display, displayOutput, port, backing, links.first)
            client.start(
                GraphicsDemo.self,
                granting: GraphicsGrant(
                    console: DomainServices.mintConsole(writingTo: output, heldBy: client.holder),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: client.holder),
                    surfaces: surfaces.first, shown: shown.second, now: { Machine.readCounter() }))

            ConsoleChannel.drain(
                [output, compositorOutput, displayOutput], into: &console,
                lineStart: TypedDomainDemonstration.lineStart)
            let clientEnd = client.join()
            let compositorEnd = compositor.join()
            let displayEnd = display.join()
            screen.done.wait()
            console.writeDiagnostic("graphics: peak arena bytes ")
            console.write(decimal: client.peakArenaBytes)
            console.write(", counter Hz ")
            console.write(decimal: Machine.counterFrequency)
            console.write("\n")

            return clientEnd.isFinish && compositorEnd.isFinish && displayEnd.isFinish
                && account.reservationsGranted == (short ? 0 : 1)
                && account.pagesInUse == 0 && backing.pagesInUse == 0 && port.isQuiet
        }

        private static func startCompositor(
            _ domain: TypedDomain, _ output: ConsoleChannel, _ surfaces: consuming Receiver<Surface>,
            _ shown: consuming Sender<Surface>, _ links: consuming Receiver<DisplayLink>, interrupt: Bool
        ) -> ScreenHold {
            let last = DomainServices.makeChannel(
                of: Bool.self, capacity: 1, senderHeldBy: domain.holder, receiverHeldBy: .kernel)
            let hold = DomainServices.makeChannel(
                of: Bool.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: domain.holder)
            let grant = CompositorGrant(
                console: DomainServices.mintConsole(writingTo: output, heldBy: domain.holder),
                surfaces: surfaces, shown: shown, displays: links, lastShown: last.first, hold: hold.second)

            if interrupt {
                domain.start(InterruptedCompositor.self, granting: grant)
            } else {
                domain.start(Compositor.self, granting: grant)
            }

            return ScreenHold(shown: last.second, hold: hold.first)
        }

        /// Closing the link sender here lets the compositor end even if the driver refuses the mode.
        private static func startDisplay(
            _ domain: TypedDomain, _ output: ConsoleChannel, _ port: VirtioPort, _ account: PageAccount,
            _ links: consuming Sender<DisplayLink>
        ) {
            let frames = DomainServices.makeChannel(
                of: AttachedBuffer.self, capacity: 1, senderHeldBy: domain.holder, receiverHeldBy: .kernel)
            let drawn = DomainServices.makeChannel(
                of: AttachedBuffer.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: domain.holder)
            _ = links.sendWithoutWaiting(DisplayLink(frames: frames.second, drawn: drawn.first))
            domain.start(
                Display.self,
                granting: DisplayGrant(
                    console: DomainServices.mintConsole(writingTo: output, heldBy: domain.holder),
                    device: DomainServices.mintVirtio(over: port, heldBy: domain.holder),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: domain.holder),
                    frames: frames.first, drawn: drawn.second, faultsAfterFrames: nil))
        }
    }
#endif
