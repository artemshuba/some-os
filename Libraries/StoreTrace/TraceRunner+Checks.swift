import _Concurrency

/// How what the store has is held against the model.
extension TraceRunner where Target: ~Copyable {
    /// Opens the store again, and checks that each collection is where it was left: the commit that nobody was told of
    /// is there with all that it should have, or not at all.
    mutating func recover() async throws(TraceInterruption) {
        tally.lossCount += 1
        model.sessions = [TraceModel.Session?](repeating: nil, count: TraceModel.sessionCount)
        let commit = uncertain
        uncertain = nil
        tally.uncertainCount += commit == nil ? 0 : 1

        do throws(TraceInterruption) {
            try await target.reopen()

            for collection in 0..<TraceModel.collectionCount {
                let revision = try await target.open(0, on: collection, before: nil)

                // The power may go again before anybody saw this, and take it back.
                if let commit, commit.collection == collection, revision == model.newest(of: collection) + 1 {
                    model.commit(commit.entries, to: collection)
                    lastCommitted = collection
                    tally.foundCount += 1
                }

                try require(
                    revision == model.newest(of: collection),
                    "revision \(revision) of \(collection) is the newest, not \(model.newest(of: collection))")
                try await look(in: 0, at: model.entries(of: collection, at: revision) ?? .init(), of: collection)
            }
        } catch {
            guard case .wrong = error else {
                throw .wrong("the store did not come back: \(Self.text(of: error))")
            }

            throw error
        }
    }

    /// Reads every revision of `collection` that the store still has, the newest first.
    mutating func checkRevisions(of collection: Int) async throws(TraceInterruption) {
        var limit: UInt64?

        while limit != 0 {
            let revision = try await target.open(0, on: collection, before: limit)
            let isRight = limit.map { revision < $0 } ?? (revision == model.newest(of: collection))

            guard isRight, let entries = model.entries(of: collection, at: revision) else {
                throw .wrong("revision \(revision) of \(collection) comes before \(limit ?? 0)")
            }

            try await look(in: 0, at: entries, of: collection)
            tally.olderCount += limit != nil && revision > 0 ? 1 : 0
            limit = revision
        }
    }

    /// Checks that `session`, which was opened to read a revision of `collection`, finds `entries`, and ends it.
    private mutating func look(
        in session: Int, at entries: TraceEntries, of collection: Int
    ) async throws(TraceInterruption) {
        model.sessions[session] = TraceModel.Session(collection: collection, isTransaction: false, entries: entries)
        try await check(session, for: entries)
        await close(session)
    }

    /// Checks that `session` finds `entries`, all of them.
    mutating func check(_ session: Int, for entries: TraceEntries) async throws(TraceInterruption) {
        for name in 0..<TraceEntries.nameCount {
            tally.readCount += 1

            guard try await target.finds(entries[name], as: name, in: session) else {
                throw .wrong("session \(session) finds something else as name \(name)")
            }
        }
    }

    /// Throws ``TraceInterruption/wrong(_:)`` with `text` unless `isRight`.
    func require(_ isRight: Bool, _ text: @autoclosure () -> String) throws(TraceInterruption) {
        guard isRight else {
            throw .wrong(text())
        }
    }

    /// What `interruption` is.
    private static func text(of interruption: TraceInterruption) -> String {
        switch interruption {
        case .noRoom: "it has no room"
        case .failed: "it failed"
        case .lost, .lostPower: "it was lost again"
        case .wrong(let text): text
        }
    }
}
