import StoreTrace

@testable import StoreFormat

/// What is no client's: making room, scrubs, and all that goes wrong.
extension EngineTarget {
    /// The most steps of a cycle or a scrub that one step of a trace takes.
    private static let maximumStepCount: UInt32 = 24

    /// The most requests a step may do before the one that is refused, each as likely as the others.
    private static let refusalSpans = [2, 8, 32, 128]

    /// The same for the requests after a flush, which are the writes of a publication's copies and another flush.
    private static let publicationSpan = 3

    mutating func disturb(_ step: TraceStep, _ model: TraceModel) async throws(TraceInterruption) {
        let stepCount = 1 + step.second % Self.maximumStepCount

        switch step.kind {
        case .reclaim: try await goOnReclaiming(stepCount)
        case .scrub: try await goOnScrubbing(stepCount)
        case .stop: try stopReclaiming()
        case .publish: try await publish()
        case .settle: try await settle()
        case .refuse:
            let isAfterFlush = step.first.isMultiple(of: 2)
            let span =
                isAfterFlush ? Self.publicationSpan : Self.refusalSpans[Int(step.first / 2) % Self.refusalSpans.count]
            faults.refuse(Int(step.second) % span, afterFlush: isAfterFlush)
        case .damage: try await damageCopy(step)
        case .destroy: try await DestroyedStore.check(step, insteadOf: &self, model)
        case .losePower:
            let loss = faults.losePower(UInt64(step.second))
            disk = loss.disk
            faults.start(on: disk)
            throw .lostPower(lacksLastStep: loss.lacksLastStep)
        default:
            break
        }
    }

    /// Takes a cycle on by `stepCount` steps, or begins one.
    private mutating func goOnReclaiming(_ stepCount: UInt32) async throws(TraceInterruption) {
        do throws(StoreFailure) {
            engine.startReclaiming(limits)

            for _ in 0..<stepCount {
                if try await engine.reclaim() != nil {
                    faults.counts.cycleCount += 1
                    return
                }
            }
        } catch {
            throw interruption(for: error)
        }
    }

    /// Stops the cycle under way. A scrub beside which there is none goes on, and later steps finish it.
    private mutating func stopReclaiming() throws(TraceInterruption) {
        let wasScrubbing = engine.isScrubbing
        engine.stopReclaiming()
        faults.counts.scrubStopCount += wasScrubbing ? 1 : 0

        guard !engine.isReclaiming, engine.isScrubbing == wasScrubbing else {
            throw .wrong("a stop of the collector left it going, or ended a scrub")
        }
    }

    /// Takes a scrub on by `stepCount` steps, or begins one when no cycle is under way.
    private mutating func goOnScrubbing(_ stepCount: UInt32) async throws(TraceInterruption) {
        guard !engine.isReclaiming else {
            return
        }

        var goesOn = true

        do throws(StoreFailure) {
            startScrubbing()

            for _ in 0..<stepCount where goesOn {
                goesOn = try await engine.goOnScrubbing()
            }
        } catch {
            throw interruption(for: error)
        }

        if !goesOn {
            try checkReport()
        }
    }

    /// Begins a scrub, unless one is under way.
    private mutating func startScrubbing() {
        if engine.startScrubbing(limits) {
            faults.startScrub()
        }
    }

    /// Publishes the same state once more.
    private mutating func publish() async throws(TraceInterruption) {
        do throws(StoreFailure) {
            try await engine.checkpoint()
        } catch {
            throw interruption(for: error)
        }
    }

    /// Makes room and scrubs with no session open, and checks that just what is reached is in use, and all whole.
    private mutating func settle() async throws(TraceInterruption) {
        do throws(StoreFailure) {
            engine.stopReclaiming()
            try await engine.reclaimAll(limits)
            faults.counts.cycleCount += 1
        } catch {
            throw interruption(for: error)
        }

        faults.endRefusal(on: disk)
        try await checkNothingElseIsTaken()

        do throws(StoreFailure) {
            startScrubbing()

            while try await engine.goOnScrubbing() {}
        } catch {
            throw interruption(for: error)
        }

        try checkReport()
        try await checkEverythingIsWhole()
    }

    /// Has one copy of anything published go bad, whose other copy is whole.
    private mutating func damageCopy(_ step: TraceStep) async throws(TraceInterruption) {
        let damagedBlocks = disk.damagedBlocks
        let pairs = try await published().copies.filter {
            damagedBlocks.isDisjoint(with: [$0.primary, $0.mirror])
        }

        guard !pairs.isEmpty else {
            return
        }

        // A cycle that has memory for two objects comes back to the others by their first copies alone. One with the
        // memory it has in the kernel keeps all of the store's own that lie on its way.
        let mayLoseFirst = limits.walk.objectCount >= ReclaimLimits().walk.objectCount
        let pair = pairs[Int(step.second) % pairs.count]
        disk.damage(mayLoseFirst && step.first.isMultiple(of: 2) ? pair.primary : pair.mirror)
        faults.counts.damageCount += 1
    }
}
