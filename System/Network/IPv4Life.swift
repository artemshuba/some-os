#if EFI_KERNEL || SELFTEST_NET || SELFTEST_TCP
    import IPv4
    import NetworkDevice
    import NetworkLink
    import NetworkService
    import Support
    import Transport
    import someOS

    /// A new service and new channel endpoints accompany each driver life.
    final class IPv4Life {
        /// How many ticks the service has for the answer to a question.
        private static let answerTicks = 2 * BootTicks.ticksPerSecond

        /// How many grants of listeners can wait for the service: one for each port, and one for a server
        /// that started again.
        private static let grantCapacity = 8

        let client = TypedDomain(name: NetworkService.name)

        private let dma = PageAccount(pageLimit: NetworkDevice.receiveCount + 1)
        private let delivery = PageAccount(pageLimit: NetworkService.receiveCount)
        private let outgoing = PageAccount(pageLimit: NetworkService.transmitCount)
        private let clock: DomainClock
        private let transport: TransportSettings?
        private let sources: [ListenerSource]
        private var questions: Sender<Bool>?
        private var grants: Sender<ListenerGrant>?
        private var progress: Receiver<NetworkProgress>?

        /// Both driver copies and all service messages have been released.
        private var returnedPages: Bool {
            dma.pagesInUse == 0 && delivery.pagesInUse == 0 && outgoing.pagesInUse == 0
        }

        /// Whether the service has ended, or never began.
        var isOver: Bool { progress?.isAbandoned != false }

        /// A life whose service lives by `clock`, and takes TCP connections if `transport` is there, on the
        /// ports of `sources`.
        init(clock: DomainClock, transport: TransportSettings? = nil, sources: [ListenerSource] = []) {
            self.clock = clock
            self.transport = transport
            self.sources = sources
        }

        /// Starts the consumer first so its link endpoints have a live owner at driver startup.
        func start(_ driver: TypedDomain, port: VirtioPort) -> NetworkGrant {
            let device = DomainServices.makeChannel(
                of: VirtioDevice.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: driver.holder)
            let capability = DomainServices.mintVirtio(over: port, heldBy: .kernel)
            guard device.first.sendWithoutWaiting(capability) else { panic("net: bootstrap failed") }

            // The service's own receivers travel in a message, which makes them its own on arrival.
            let rx = DomainServices.makeChannel(
                of: LinkFrame.self, capacity: NetworkService.receiveCount, senderHeldBy: driver.holder,
                receiverHeldBy: .kernel)
            let receipts = DomainServices.makeChannel(
                of: LinkReport.self, capacity: 1, senderHeldBy: driver.holder, receiverHeldBy: .kernel)
            let inquiry = DomainServices.makeChannel(
                of: Bool.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: .kernel)
            let grants = DomainServices.makeChannel(
                of: ListenerGrant.self, capacity: Self.grantCapacity, senderHeldBy: .kernel,
                receiverHeldBy: .kernel)
            for source in sources {
                if let grant = source.nextGrant(), !grants.first.sendWithoutWaiting(grant) {
                    panic("net: listener transfer failed")
                }
            }

            let ports = DomainServices.makeChannel(
                of: ServicePorts.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: client.holder)
            let owner = Pair(inquiry.second, grants.second)
            guard ports.first.sendWithoutWaiting(Pair(Pair(rx.second, receipts.second), owner)) else {
                panic("net: ports transfer failed")
            }

            let tx = DomainServices.makeChannel(
                of: LinkFrame.self, capacity: NetworkService.transmitCount, senderHeldBy: client.holder,
                receiverHeldBy: driver.holder)
            let feedback = DomainServices.makeChannel(
                of: NetworkProgress.self, capacity: 1, senderHeldBy: client.holder, receiverHeldBy: .kernel)
            questions = consume inquiry.first
            self.grants = consume grants.first
            progress = consume feedback.second

            client.start(
                NetworkService.self,
                granting: ServiceGrant(
                    address: IPv4Address(10, 0, 2, 15), prefixLength: 24, gateway: IPv4Address(10, 0, 2, 2),
                    ports: ports.second, output: tx.first,
                    allowance: DomainServices.mintAllowance(over: outgoing, heldBy: client.holder),
                    clock: DomainServices.mintClock(over: clock, heldBy: client.holder), transport: transport,
                    progress: feedback.first))

            return NetworkGrant(
                device: device.second, dma: DomainServices.mintAllowance(over: dma, heldBy: driver.holder),
                delivery: DomainServices.mintAllowance(over: delivery, heldBy: driver.holder),
                input: tx.second, output: rx.first, reports: receipts.first)
        }

        /// Has the service listen on the port of `source` in place of the listener it has there, for a
        /// server that started again; returns false when the service is gone.
        ///
        /// - Context: Thread, under the kernel lock.
        @discardableResult
        func listen(to source: ListenerSource) -> Bool {
            guard let grant = source.nextGrant() else {
                return false
            }

            return grants?.sendWithoutWaiting(grant) == true
        }

        /// Asks the service for its counts and sleeps until they come; nil when they do not.
        ///
        /// - Context: Boot thread, with no other question under way.
        func counts() -> NetworkProgress? {
            guard questions?.sendWithoutWaiting(true) == true else { return nil }

            for _ in 0..<Self.answerTicks {
                Scheduler.sleep(ticks: 1)

                if let counts = progress?.receiveWithoutWaiting() { return counts }
                if isOver { return nil }
            }

            return nil
        }

        /// Waits for the service to see that its driver is gone, and ends it if it does not. Returns
        /// whether it ended by itself and returned its pages. The owner of the clock checks its waits
        /// once every server that shares it has ended.
        func endsWithItsDriver() -> Bool {
            for _ in 0..<Self.answerTicks where !isOver {
                Scheduler.sleep(ticks: 1)
            }

            let ended = isOver
            if !ended { client.stop() }
            return client.join().isFinish && ended && returnedPages
        }
    }
#endif
