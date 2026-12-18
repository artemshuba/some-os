#if SELFTEST_DOMAIN_STOPS
    /// What came of one round of a sweep: the domains it ran, joined, and whatever went wrong with them.
    struct StopRound {
        /// Whether the domain swept was ended at its moment, not finished before.
        var hasEndedIt = false

        /// The faults of the CPU the round's domains ended by, which the exception log shows.
        private(set) var faultCount = 0

        /// What went wrong, the first thing only; nil when nothing did.
        private(set) var complaint: StaticString?

        /// Records `complaint` unless `isAsExpected`.
        mutating func expect(_ isAsExpected: Bool, orElse complaint: StaticString) {
            if !isAsExpected && self.complaint == nil {
                self.complaint = complaint
            }
        }

        /// Counts an ending of one of the round's domains.
        mutating func count(_ ending: DomainEnd) {
            faultCount += ending.isFaultInCode ? 1 : 0
        }

        /// Adds what came of `other`, the same round run again.
        mutating func add(_ other: StopRound) {
            hasEndedIt = other.hasEndedIt
            faultCount += other.faultCount
            complaint = complaint ?? other.complaint
        }

        /// Joins `domain` and looks at how it ended, as its ``TypedDomain/plannedStop`` says when it has one,
        /// which it then loses.
        mutating func join(_ domain: TypedDomain) {
            let ending = domain.join()
            let stop = domain.plannedStop
            domain.plannedStop = nil
            count(ending)
            expect(domain.lateJobCount == 0, orElse: "a task woke after its domain ended")

            guard let stop, stop.hasEndedIt else {
                return
            }

            switch stop.ending {
            case .stopAfterEntry, .stopWaiting:
                expect(ending.isStop, orElse: "the stopped domain ended otherwise")

            case .faultAfterEntry: expect(ending.isFaultInCode, orElse: "the faulted domain ended otherwise")
            }
        }
    }
#endif
