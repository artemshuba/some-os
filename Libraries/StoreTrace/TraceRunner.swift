import _Concurrency

/// Has a store do the steps of a trace, and holds every answer against what it should be.
public struct TraceRunner<Target: TraceTarget & ~Copyable>: ~Copyable {
    /// A commit of which nobody was told whether it was done.
    struct Uncertain {
        /// Its collection.
        let collection: Int

        /// What it would have the collection hold.
        let entries: TraceEntries
    }

    /// The store.
    public var target: Target

    /// What it should hold.
    public internal(set) var model = TraceModel()

    /// What came to pass so far.
    public internal(set) var tally = TraceTally()

    /// The collection that the last step committed to, or whose unanswered commit it found done; nil when there is
    /// none.
    var lastCommitted: Int?

    /// The commit that was under way when the store was lost.
    var uncertain: Uncertain?

    /// How many values were made: the next one's seed.
    var valueCount: UInt64 = 0

    /// A trace on `target`, a store whose collections are empty.
    public init(on target: consuming Target) {
        self.target = target
    }

    /// Has `step` be done.
    ///
    /// - Throws: ``TraceInterruption/wrong(_:)`` alone, when the store does not do what it should.
    public mutating func perform(_ step: TraceStep) async throws(TraceInterruption) {
        tally.stepCount += 1

        if step.kind != .losePower {
            lastCommitted = nil
        }

        let session = sessionIndex(of: step)

        do throws(TraceInterruption) {
            try await carryOut(step, in: session)
        } catch {
            switch error {
            case .noRoom:
                tally.refusalCount += 1
                await close(session)
            case .failed:
                tally.failureCount += 1

                if step.kind == .commit {
                    await close(session)
                }
            case .lost:
                try await recover()
            case .lostPower(let lacksLastStep):
                if lacksLastStep, let collection = lastCommitted {
                    uncertain = Uncertain(collection: collection, entries: model.takeBackCommit(to: collection))
                }

                lastCommitted = nil
                try await recover()
            case .wrong:
                throw error
            }
        }
    }

    /// Settles the store, again when it is lost meanwhile, and checks every revision it still has.
    ///
    /// - Throws: ``TraceInterruption/wrong(_:)`` alone, also when something refuses to be read.
    public mutating func finish() async throws(TraceInterruption) {
        var lossCount: Int
        let failureCount = tally.failureCount + tally.refusalCount

        repeat {
            lossCount = tally.lossCount
            try await perform(TraceStep(.settle))
        } while tally.lossCount > lossCount

        try require(tally.failureCount + tally.refusalCount == failureCount, "the store cannot be read to its end")
    }

    // MARK: - Steps

    /// The session that `step` is for: the one it says, or for a change the next that has a transaction.
    private func sessionIndex(of step: TraceStep) -> Int {
        let wanted = Int(step.session) % TraceModel.sessionCount

        switch step.kind {
        case .put, .write, .truncate, .rename, .remove, .restore, .commit:
            for count in 0..<TraceModel.sessionCount {
                let index = (wanted + count) % TraceModel.sessionCount

                if let session = model.sessions[index], session.isTransaction {
                    return index
                }
            }

            return wanted
        default:
            return wanted
        }
    }

    /// Does `step` in `session`.
    private mutating func carryOut(_ step: TraceStep, in session: Int) async throws(TraceInterruption) {
        switch step.kind {
        case .begin: try await begin(session, step)
        case .open: try await open(session, step)
        case .close: await close(session)
        case .check: try await check(session)
        case .put, .write, .truncate, .rename, .remove, .restore, .commit:
            guard let open = model.sessions[session], open.isTransaction else {
                return try await begin(session, step)
            }

            try await change(session, open.entries, step)
        case .settle:
            for other in 0..<TraceModel.sessionCount {
                await close(other)
            }

            try await target.disturb(step, model)

            for collection in 0..<TraceModel.collectionCount {
                try await checkRevisions(of: collection)
            }
        case .reclaim, .scrub, .publish, .losePower, .refuse, .damage, .destroy, .stop:
            try await target.disturb(step, model)
        }
    }

    /// Does `step` in the transaction of `session`, which sees `entries`.
    private mutating func change(
        _ session: Int, _ entries: TraceEntries, _ step: TraceStep
    ) async throws(TraceInterruption) {
        switch step.kind {
        case .put: try await put(session, entries, step)
        case .write: try await write(session, entries, step)
        case .truncate: try await truncate(session, entries, step)
        case .rename: try await rename(session, entries, step)
        case .remove: try await remove(session, entries, step)
        case .restore: try await restore(session, step)
        default: try await commit(session, entries)
        }
    }

    /// Begins a transaction in `session`, on the collection `step` chooses or the next that has none; opens a revision
    /// when all have one.
    private mutating func begin(_ session: Int, _ step: TraceStep) async throws(TraceInterruption) {
        await close(session)

        for count in 0..<TraceModel.collectionCount {
            let collection = (Int(step.first) + count) % TraceModel.collectionCount

            guard !model.hasTransaction(on: collection) else {
                continue
            }

            let base = try await target.begin(session, on: collection)
            model.sessions[session] = TraceModel.Session(
                collection: collection, isTransaction: true, entries: model.entries(of: collection, at: base) ?? .init()
            )
            return try require(
                base == model.newest(of: collection), "a transaction started from revision \(base) of \(collection)")
        }

        try await open(session, step)
    }

    /// Opens a revision of the collection `step` chooses: every other time the newest.
    private mutating func open(_ session: Int, _ step: TraceStep) async throws(TraceInterruption) {
        await close(session)
        let collection = Int(step.first) % TraceModel.collectionCount
        let newest = model.newest(of: collection)
        let limit = step.second.isMultiple(of: 2) ? nil : 1 + UInt64(step.second / 2) % (newest + 1)
        let revision = try await target.open(session, on: collection, before: limit)
        let entries = model.entries(of: collection, at: revision)
        model.sessions[session] = TraceModel.Session(
            collection: collection, isTransaction: false, entries: entries ?? .init())

        try require(
            entries != nil && limit.map({ revision < $0 }) ?? (revision == newest),
            "revision \(revision) of \(collection) was opened, where \(newest) is the newest")
    }

    /// Ends `session`, if it is open.
    mutating func close(_ session: Int) async {
        guard model.sessions[session] != nil else {
            return
        }

        model.sessions[session] = nil
        await target.close(session)
    }

    /// Reads all that `session` sees.
    private mutating func check(_ session: Int) async throws(TraceInterruption) {
        guard let entries = model.sessions[session]?.entries else {
            return
        }

        try await check(session, for: entries)
    }
}
