import StoreFormat

/// What a store should hold, kept by a test beside the store, and written as the host's decoder
/// (`Tools/read-store-2.py`) writes what it finds.
struct StoreChronicle {
    /// One revision of a collection.
    private struct Revision {
        /// Its number.
        let number: Int

        /// The generation its commit published.
        let generation: Int

        /// The entries, each with a description of its value.
        let entries: [StoreName: String]

        /// The lines of the entries, in the order of their names.
        var lines: [String] { entries.sorted { $0.key < $1.key }.map { "  \($0.key.text): \($0.value)" } }
    }

    /// One collection.
    private struct Collection {
        /// Whether it keeps older revisions.
        let keepsHistory: Bool

        /// The newest revision.
        var head: Revision

        /// The older ones that are kept.
        var older: [Revision] = []
    }

    /// The store's generation.
    private var generation = 1

    /// The generation of the current state, and of the one before; 0 for none.
    private var states = (current: 1, before: 0)

    /// The collections of the current state.
    private var collections: [StoreName: Collection] = [:]

    /// The newest revisions of the state before.
    private var headsBefore: [StoreName: Revision] = [:]

    /// The entries of the newest revision of `name`.
    func entries(of name: StoreName) -> [StoreName: String] {
        collections[name]?.head.entries ?? [:]
    }

    /// The entries of revision `number` of `name`, which is kept.
    func entries(of name: StoreName, at number: Int) -> [StoreName: String] {
        collections[name]?.older.first { $0.number == number }?.entries ?? [:]
    }

    /// Notes that `entries` became the next revision of `name`.
    mutating func commit(_ entries: [StoreName: String], to name: StoreName, keepsHistory: Bool = true) {
        headsBefore = collections.mapValues { $0.head }
        generation += 1
        states = (generation, states.current)
        let number = (collections[name]?.head.number ?? 0) + 1
        let revision = Revision(number: number, generation: generation, entries: entries)

        guard var collection = collections[name] else {
            collections[name] = Collection(keepsHistory: keepsHistory, head: revision)
            return
        }

        if keepsHistory {
            collection.older.append(collection.head)
        }

        collection.head = revision
        collections[name] = collection
    }

    /// Notes that revisions `numbers` of `name` were let go.
    mutating func removeRevisions(_ numbers: [Int], of name: StoreName) {
        generation += 1
        collections[name]?.older.removeAll { numbers.contains($0.number) }
    }

    /// Notes that the same was published again.
    mutating func checkpoint() {
        generation += 1
    }

    /// Everything the store holds, a line for each thing.
    func lines() -> [String] {
        var lines = ["generation \(generation), state \(states.current)"]
        let sorted = collections.sorted { $0.key < $1.key }

        for (name, collection) in sorted {
            let alone = collection.keepsHistory ? "" : " alone"
            lines.append("\(name.text) \(collection.head.number)\(alone), made in \(collection.head.generation)")
            lines += collection.head.lines
        }

        for (name, collection) in sorted where collection.keepsHistory {
            for revision in collection.older {
                lines.append("\(name.text) \(revision.number) before, made in \(revision.generation)")
                lines += revision.lines
            }
        }

        guard states.before > 0 else {
            return lines
        }

        lines.append("state \(states.before) before")

        for (name, revision) in headsBefore.sorted(by: { $0.key < $1.key }) {
            lines.append("\(name.text) \(revision.number)")
            lines += revision.lines
        }

        return lines
    }
}

extension SampleDocument {
    /// The document as the host's decoder describes it.
    var described: String { "\(title), \(changeCount) changes, \(body.count) bytes" }
}
