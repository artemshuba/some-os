#if SELFTEST_NET
    import NetworkDevice
    import NetworkLink
    import NetworkProbe
    import Support
    import someOS

    /// A fresh peer, channels and budgets for one driver lifetime. Only the diagnostic copy
    /// stays in the boot thread over the induced fault. No old endpoint reaches a new life.
    final class NetworkLife {
        let client = TypedDomain(name: NetworkProbe.name)
        let dma = PageAccount(pageLimit: NetworkDevice.receiveCount + 1)
        let delivery = PageAccount(pageLimit: NetworkDevice.deliveryCount)
        let outgoing = PageAccount(pageLimit: 1)
        var retained: Receiver<LinkFrame>?
        var resume: Sender<Bool>?
        var result: Receiver<LinkReport>?

        var balanced: Bool {
            dma.pagesInUse == 0 && delivery.pagesInUse == 0 && outgoing.pagesInUse == 0
        }

        func start(_ driver: TypedDomain, port: VirtioPort, exchange: Bool) -> NetworkGrant {
            let device = DomainServices.makeChannel(
                of: VirtioDevice.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: driver.holder)
            let capability = DomainServices.mintVirtio(over: port, heldBy: .kernel)
            guard device.first.sendWithoutWaiting(capability) else { panic("net: bootstrap failed") }

            let rx = DomainServices.makeChannel(
                of: LinkFrame.self, capacity: NetworkDevice.deliveryCount, senderHeldBy: driver.holder,
                receiverHeldBy: .kernel)
            // Let the client drop only RX while keeping its borrowed grant for a final TX.
            let inbox = DomainServices.makeChannel(
                of: Receiver<LinkFrame>.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: client.holder)
            guard inbox.first.sendWithoutWaiting(rx.second) else { panic("net: receiver transfer failed") }
            let tx = DomainServices.makeChannel(
                of: LinkFrame.self, capacity: 1, senderHeldBy: client.holder, receiverHeldBy: driver.holder)
            let receipts = DomainServices.makeChannel(
                of: LinkReport.self, capacity: 1, senderHeldBy: driver.holder, receiverHeldBy: client.holder)
            let proof = DomainServices.makeChannel(
                of: LinkFrame.self, capacity: 1, senderHeldBy: client.holder, receiverHeldBy: .kernel)
            let gate = DomainServices.makeChannel(
                of: Bool.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: client.holder)
            let feedback = DomainServices.makeChannel(
                of: LinkReport.self, capacity: 3, senderHeldBy: client.holder, receiverHeldBy: .kernel)
            retained = consume proof.second
            resume = consume gate.first
            result = consume feedback.second

            client.start(
                NetworkProbe.self,
                granting: ProbeGrant(
                    output: tx.first, input: inbox.second, reports: receipts.second,
                    allowance: DomainServices.mintAllowance(over: outgoing, heldBy: client.holder),
                    retained: proof.first, resume: gate.second, result: feedback.first, exchange: exchange))

            return NetworkGrant(
                device: device.second, dma: DomainServices.mintAllowance(over: dma, heldBy: driver.holder),
                delivery: DomainServices.mintAllowance(over: delivery, heldBy: driver.holder),
                input: tx.second, output: rx.first, reports: receipts.first)
        }

        /// A copy still belongs to the old delivery account and must survive the reset unchanged.
        func verifyCopy(address: UInt64) -> Bool {
            guard delivery.pagesInUse == 1, let frame = retained?.receiveWithoutWaiting(),
                ProbePacket.matches(frame, sequence: 301, address: address)
            else { return false }

            _ = consume frame
            return delivery.pagesInUse == 0
        }
    }
#endif
