#if SELFTEST_NET
    import IPv4
    import NetworkDevice
    import NetworkLink
    import NetworkService
    import Support
    import someOS

    /// A new service and new channel endpoints accompany each driver life.
    final class IPv4Life {
        let client = TypedDomain(name: NetworkService.name)
        let dma = PageAccount(pageLimit: NetworkDevice.receiveCount + 1)
        let delivery = PageAccount(pageLimit: NetworkDevice.deliveryCount)
        let outgoing = PageAccount(pageLimit: 1)
        var clock: Sender<UInt64>?
        var progress: Receiver<NetworkProgress>?

        /// Both driver copies and all service messages have been released.
        var balanced: Bool {
            dma.pagesInUse == 0 && delivery.pagesInUse == 0 && outgoing.pagesInUse == 0
        }

        /// Starts the consumer first so its link endpoints have a live owner at driver startup.
        func start(_ driver: TypedDomain, port: VirtioPort) -> NetworkGrant {
            let device = DomainServices.makeChannel(
                of: VirtioDevice.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: driver.holder)
            let capability = DomainServices.mintVirtio(over: port, heldBy: .kernel)
            guard device.first.sendWithoutWaiting(capability) else { panic("net: bootstrap failed") }

            let rx = DomainServices.makeChannel(
                of: LinkFrame.self, capacity: NetworkDevice.deliveryCount, senderHeldBy: driver.holder,
                receiverHeldBy: client.holder)
            let tx = DomainServices.makeChannel(
                of: LinkFrame.self, capacity: 1, senderHeldBy: client.holder, receiverHeldBy: driver.holder)
            let receipts = DomainServices.makeChannel(
                of: LinkReport.self, capacity: 1, senderHeldBy: driver.holder, receiverHeldBy: client.holder)
            let ticks = DomainServices.makeChannel(
                of: UInt64.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: client.holder)
            let feedback = DomainServices.makeChannel(
                of: NetworkProgress.self, capacity: 1, senderHeldBy: client.holder, receiverHeldBy: .kernel)
            clock = consume ticks.first
            progress = consume feedback.second

            client.start(
                NetworkService.self,
                granting: ServiceGrant(
                    address: IPv4Address(10, 0, 2, 15), prefixLength: 24, gateway: IPv4Address(10, 0, 2, 2),
                    input: rx.second, output: tx.first, reports: receipts.second,
                    allowance: DomainServices.mintAllowance(over: outgoing, heldBy: client.holder),
                    clock: ticks.second, progress: feedback.first))

            return NetworkGrant(
                device: device.second, dma: DomainServices.mintAllowance(over: dma, heldBy: driver.holder),
                delivery: DomainServices.mintAllowance(over: delivery, heldBy: driver.holder),
                input: tx.second, output: rx.first, reports: receipts.first)
        }
    }
#endif
