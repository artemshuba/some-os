#if SELFTEST_DOMAIN_STOPS
    import Checker
    import Filler
    import Support
    import someOS

    /// The filler and the checker, one of them stopped: page buffers in hand, queued and on their way.
    ///
    /// - Context: Thread, after `Scheduler.start()`.
    enum BufferStops {
        /// Runs the two, the filler ended by `stop`.
        static func runStoppingFiller(_ stop: PlannedStop) -> StopRound {
            let filler = TypedDomain(name: Filler.name)
            filler.plannedStop = stop
            return run(filler, TypedDomain(name: Checker.name))
        }

        /// Runs the two, the checker ended by `stop`.
        static func runStoppingChecker(_ stop: PlannedStop) -> StopRound {
            let checker = TypedDomain(name: Checker.name)
            checker.plannedStop = stop
            return run(TypedDomain(name: Filler.name), checker)
        }

        /// Runs `filler` and `checker` as ``BufferDemonstration`` does, and drops what they give the kernel.
        private static func run(_ filler: TypedDomain, _ checker: TypedDomain) -> StopRound {
            let fillerChannel = ConsoleChannel(name: Filler.name)
            let checkerChannel = ConsoleChannel(name: Checker.name, sharingReadinessWith: fillerChannel)
            let toChecker = DomainServices.makeChannel(
                of: PageBuffer.self, capacity: 1, senderHeldBy: filler.holder, receiverHeldBy: checker.holder)
            let toFiller = DomainServices.makeChannel(
                of: PageBuffer.self, capacity: 1, senderHeldBy: checker.holder, receiverHeldBy: filler.holder)
            let toKernel = DomainServices.makeChannel(
                of: PageBuffer.self, capacity: 1, senderHeldBy: filler.holder, receiverHeldBy: .kernel)
            let returned = toKernel.second

            filler.start(
                Filler.self,
                granting: FillerGrant(
                    console: DomainServices.mintConsole(writingTo: fillerChannel, heldBy: filler.holder),
                    allowance: DomainServices.mintAllowance(
                        over: PageAccount(pageLimit: Filler.allowancePages), heldBy: filler.holder),
                    toChecker: toChecker.first, fromChecker: toFiller.second, toKernel: toKernel.first))
            checker.start(
                Checker.self,
                granting: CheckerGrant(
                    console: DomainServices.mintConsole(writingTo: checkerChannel, heldBy: checker.holder),
                    allowance: DomainServices.mintAllowance(
                        over: PageAccount(pageLimit: Checker.allowancePages), heldBy: checker.holder),
                    fromFiller: toChecker.second, toFiller: toFiller.first))

            var output = DiscardedOutput()
            ConsoleChannel.drain([fillerChannel, checkerChannel], into: &output, lineStart: "")

            var round = StopRound()
            round.join(filler)
            round.join(checker)
            _ = consume returned
            return round
        }
    }
#endif
