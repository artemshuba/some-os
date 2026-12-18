#if SELFTEST_DOMAIN_STOPS
    import Drivers
    import Support

    /// Ends one domain at each of its kernel entries in turn, or at each of its waits, a round for each, and
    /// checks after every round that the kernel holds what it held before.
    ///
    /// The last round is the one in which the domain finished before its moment came. The number of entries
    /// varies by a few from round to round, as the cores interleave.
    struct StopSweep {
        /// A moment no domain reaches: its round runs to the end.
        private static let neverReached = Int.max

        /// How many times in a sweep a list the kernel keeps may grow: its threads ready, asleep and finished,
        /// its jobs, its domains, its slots. Each doubles as it grows, and never shrinks.
        private static let growthLimit = 6

        private static let emptyReason: StaticString = "a sweep of stops ended its domain nowhere"
        private static let keptReason: StaticString = "a typed domain that was ended left something behind"

        /// The start of every line of the sweeps.
        ///
        /// Part of the boot-test interface: the test of stops requires the `STOPS_…_LINE`s in mk/boot-lines.mk.
        static let lineStart: StaticString = "domain stops: "

        /// What the sweep ends, how and at which moments, for its line.
        let name: StaticString

        /// How the domain ends, and at which moments.
        let ending: PlannedStop.Ending

        /// Runs the domains once, the one swept ended by the stop given, and joins them all.
        let runDomains: (PlannedStop) -> StopRound

        /// Runs the rounds and writes the sweep's line; returns how many faults of the CPU its domains took.
        /// Panics at the first round that left something behind, after a line that says what.
        func run(writingTo console: inout Console) -> Int {
            // Two rounds let the heap take the regions it keeps: a whole one and one ended early.
            var faultCount = runRound(atMoment: Self.neverReached).faultCount
            faultCount += runRound(atMoment: 1).faultCount

            var before = KernelHoldings.now
            var momentNumber = 0
            var growthCount = 0
            var isFinished = false

            while !isFinished {
                momentNumber += 1
                var round = runRound(atMoment: momentNumber)

                // A list of the kernel's grew, or the domains left a block: only the second happens again.
                if KernelHoldings.now.differsOnlyInHeap(from: before) && growthCount < Self.growthLimit {
                    growthCount += 1
                    before = KernelHoldings.now
                    round.add(runRound(atMoment: momentNumber))
                }

                check(round, atMoment: momentNumber, against: before, writingTo: &console)
                faultCount += round.faultCount
                isFinished = !round.hasEndedIt
            }

            let endedCount = momentNumber - 1

            guard endedCount > 0 else {
                panic(Self.emptyReason)
            }

            console.writeDiagnostic(Self.lineStart)
            console.write(name)
            console.write(", and everything came back: ")
            console.write(decimal: endedCount)
            console.write(" rounds\n")
            return faultCount
        }

        /// Runs a round that ends the domain at its moment `momentNumber`. The stop goes before this returns, so
        /// that it is not taken for something the domains left.
        private func runRound(atMoment momentNumber: Int) -> StopRound {
            let stop = PlannedStop(ending, atMoment: momentNumber)
            var round = runDomains(stop)
            round.hasEndedIt = stop.hasEndedIt
            return round
        }

        /// Panics unless `round` went as it should and the kernel holds what it held `before`.
        private func check(
            _ round: StopRound,
            atMoment momentNumber: Int,
            against before: KernelHoldings,
            writingTo console: inout Console
        ) {
            let after = KernelHoldings.now

            guard round.complaint != nil || after != before || !DomainRegistry.everyLineIsAtRest else {
                return
            }

            console.writeDiagnostic(Self.lineStart)
            console.write(name)
            console.write(": round ")
            console.write(decimal: momentNumber)
            console.write(": ")
            console.write(round.complaint ?? "kept something")
            write(" free pages", from: before.freePageCount, to: after.freePageCount, writingTo: &console)
            write(" buffer pages", from: before.bufferPagesInUse, to: after.bufferPagesInUse, writingTo: &console)
            write(" heap bytes", from: before.heap.bytesInUse, to: after.heap.bytesInUse, writingTo: &console)
            write(" stacks", from: before.threadStacksInUse, to: after.threadStacksInUse, writingTo: &console)
            write(" slots", from: before.openSlotCount, to: after.openSlotCount, writingTo: &console)
            console.write("\n")
            panic(Self.keptReason)
        }

        /// Writes how a holding changed, after a comma; nothing when it did not.
        private func write(
            _ holding: StaticString,
            from before: Int,
            to after: Int,
            writingTo console: inout Console
        ) {
            guard before != after else {
                return
            }

            console.write(",")
            console.write(holding)
            console.write(" ")
            console.write(decimal: before)
            console.write(" to ")
            console.write(decimal: after)
        }
    }
#endif
