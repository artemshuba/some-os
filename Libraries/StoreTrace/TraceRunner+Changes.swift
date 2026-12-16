import _Concurrency

/// What the steps of a trace change in a transaction, in the store and in the model.
extension TraceRunner where Target: ~Copyable {
    /// Stores a document under the name `step` chooses.
    mutating func put(
        _ session: Int, _ entries: TraceEntries, _ step: TraceStep
    ) async throws(TraceInterruption) {
        let names = 0..<TraceEntries.documentNameCount
        let name = Int(step.first) % names.count
        var origin: (name: Int, document: TraceDocument)?

        if step.second & TraceShape.linkBit != 0,
            let other = entries.name(in: names, from: Int(step.second >> 16), where: Self.mayBeOrigin),
            case .document(let document) = entries[other]
        {
            origin = (other, document)
        }

        let document = TraceDocument(
            seed: nextSeed(), byteCount: TraceShape.documentByteCount(step.second),
            origin: origin.map { .init(seed: $0.document.seed, byteCount: $0.document.byteCount) })
        try await target.put(document, linkedTo: origin?.name, as: name, in: session)
        model.sessions[session]?.entries[name] = .document(document)
    }

    /// Whether a document may link to `value`: to a document that links to none, so that what one is stays short.
    private static func mayBeOrigin(_ value: TraceValue) -> Bool {
        guard case .document(let document) = value else {
            return false
        }

        return document.origin == nil
    }

    /// Writes into the large value `step` chooses.
    mutating func write(
        _ session: Int, _ entries: TraceEntries, _ step: TraceStep
    ) async throws(TraceInterruption) {
        let name = Self.largeName(step.first)
        var value = TraceLarge()

        if case .large(let found) = entries[name] {
            value = found
        }

        let seed = nextSeed()
        let run = TraceShape.run(step.second, in: value.byteCount)
        try await target.write(run.count, seed: seed, at: run.offset, to: name, in: session)
        value.write(run.count, seed: seed, at: run.offset)
        model.sessions[session]?.entries[name] = .large(value)
    }

    /// Cuts the large value `step` chooses off, if it is there.
    mutating func truncate(
        _ session: Int, _ entries: TraceEntries, _ step: TraceStep
    ) async throws(TraceInterruption) {
        let name = Self.largeName(step.first)

        guard case .large(var value) = entries[name] else {
            return
        }

        let byteCount = UInt64(step.second) % (value.byteCount + 1)
        try await target.truncate(name, to: byteCount, in: session)
        value.truncate(to: byteCount)
        model.sessions[session]?.entries[name] = .large(value)
    }

    /// Renames what is there, a large value every fourth time.
    mutating func rename(
        _ session: Int, _ entries: TraceEntries, _ step: TraceStep
    ) async throws(TraceInterruption) {
        let names =
            step.second.isMultiple(of: 4)
            ? TraceEntries.documentNameCount..<TraceEntries.nameCount : 0..<TraceEntries.documentNameCount
        let other = names.lowerBound + Int(step.second / 4) % names.count

        guard let name = entries.name(in: names, from: Int(step.first), where: { _ in true }), name != other else {
            return
        }

        try await target.rename(name, to: other, in: session)
        model.sessions[session]?.entries[other] = entries[name]
        model.sessions[session]?.entries[name] = nil
    }

    /// Removes one name that is there, or every fourth time half of them.
    mutating func remove(
        _ session: Int, _ entries: TraceEntries, _ step: TraceStep
    ) async throws(TraceInterruption) {
        let names = 0..<TraceEntries.nameCount

        guard step.second.isMultiple(of: 4) else {
            if let name = entries.name(in: names, from: Int(step.first), where: { _ in true }) {
                try await remove(name, in: session)
            }

            return
        }

        for name in names where entries[name] != nil && name % 2 == Int(step.first) % 2 {
            try await remove(name, in: session)
        }
    }

    /// Removes `name`.
    private mutating func remove(_ name: Int, in session: Int) async throws(TraceInterruption) {
        try await target.remove(name, in: session)
        model.sessions[session]?.entries[name] = nil
    }

    /// Goes back to an older revision.
    mutating func restore(_ session: Int, _ step: TraceStep) async throws(TraceInterruption) {
        guard let collection = model.sessions[session]?.collection else {
            return
        }

        let limit = 1 + UInt64(step.second) % (model.newest(of: collection) + 1)
        let revision = try await target.restore(before: limit, in: session)

        guard revision < limit, let entries = model.entries(of: collection, at: revision) else {
            throw .wrong("a transaction went back to revision \(revision) of \(collection), not before \(limit)")
        }

        model.sessions[session]?.entries = entries
    }

    /// Commits the transaction of `session`, which sees `entries`.
    mutating func commit(_ session: Int, _ entries: TraceEntries) async throws(TraceInterruption) {
        guard let collection = model.sessions[session]?.collection else {
            return
        }

        let revision: UInt64

        do throws(TraceInterruption) {
            revision = try await target.commit(session)
        } catch {
            if case .lost = error {
                uncertain = Uncertain(collection: collection, entries: entries)
            }

            throw error
        }

        model.commit(entries, to: collection)
        model.sessions[session]?.isTransaction = false
        lastCommitted = collection
        tally.commitCount += 1
        try require(
            revision == model.newest(of: collection),
            "a commit made revision \(revision) of \(collection), not \(model.newest(of: collection))")
    }

    /// The seed of the next value.
    private mutating func nextSeed() -> UInt64 {
        valueCount += 1
        return valueCount
    }

    /// The name of a large value that `choice` is for.
    private static func largeName(_ choice: UInt16) -> Int {
        let count = TraceEntries.nameCount - TraceEntries.documentNameCount
        return TraceEntries.documentNameCount + Int(choice) % count
    }
}
