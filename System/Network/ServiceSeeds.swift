#if EFI_KERNEL || SELFTEST_TCP
    import Entropy
    import Support
    import TCP
    import someOS

    /// Keys for the network service's connections, from the machine's entropy device.
    ///
    /// - Context: Boot thread. Each key takes a life of the entropy domain.
    struct ServiceSeeds {
        /// The entropy device.
        let port: VirtioPort

        /// A key no life had before, or nil when the device gives none.
        func next() -> HashKey? {
            let domain = TypedDomain(name: Entropy.name)
            let channel = DomainServices.makeChannel(
                of: EntropySeed.self, capacity: 1, senderHeldBy: domain.holder, receiverHeldBy: .kernel)

            domain.start(
                Entropy.self,
                granting: EntropyGrant(
                    console: DomainServices.mintConsole(
                        writingTo: ConsoleChannel(name: Entropy.name), heldBy: domain.holder),
                    device: DomainServices.mintVirtio(over: port, heldBy: domain.holder),
                    allowance: DomainServices.mintAllowance(
                        over: PageAccount(pageLimit: Entropy.allowancePages), heldBy: domain.holder),
                    faultsOnPurpose: false, seeds: channel.first))

            guard domain.join().isFinish, let seed = channel.second.receiveWithoutWaiting() else { return nil }

            var bytes: [UInt8] = []
            for word in [seed.first, seed.second] {
                for shift in stride(from: 0, to: UInt64.bitWidth, by: UInt8.bitWidth) {
                    bytes.append(UInt8(truncatingIfNeeded: word >> UInt64(shift)))
                }
            }

            return HashKey(bytes.span)
        }
    }
#endif
