#if SELFTEST_DOMAIN_STOPS
    import Entropy
    import Support

    /// The entropy domain, stopped: a page the device writes, its line armed, a task waiting for it.
    ///
    /// Every round drives the same device: what one leaves with it, the next meets.
    ///
    /// - Context: Thread, after `Scheduler.start()`.
    struct DeviceStops {
        /// The entropy device.
        let port: VirtioPort

        /// Runs the domain over the device, ended by `stop`.
        func run(_ stop: PlannedStop) -> StopRound {
            let entropy = TypedDomain(name: Entropy.name)
            let channel = ConsoleChannel(name: Entropy.name)
            entropy.plannedStop = stop
            entropy.start(
                Entropy.self,
                granting: EntropyGrant(
                    console: DomainServices.mintConsole(writingTo: channel, heldBy: entropy.holder),
                    device: DomainServices.mintVirtio(over: port, heldBy: entropy.holder),
                    allowance: DomainServices.mintAllowance(
                        over: PageAccount(pageLimit: Entropy.allowancePages), heldBy: entropy.holder),
                    faultsOnPurpose: false))

            var output = DiscardedOutput()
            channel.drain(into: &output, lineStart: "")

            var round = StopRound()
            round.join(entropy)
            round.expect(port.isQuiet, orElse: "the device was not reset, or a buffer stayed with it")
            return round
        }
    }
#endif
