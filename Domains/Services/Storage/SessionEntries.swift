import Store
import StoreFormat

/// The entries a session reads: a revision's, with what its transaction changed in them.
struct SessionEntries: Sendable {
    /// What is found under a name that is asked for as a large value's.
    enum LargeLookup: Sendable {
        /// The large value, as a draft that the transaction may change further.
        case found(LargeDraft)

        /// No entry.
        case absent

        /// A typed value.
        case other
    }

    /// The most names one transaction changes: what it costs the storage domain is bounded. A collection may
    /// have many more.
    private static let maximumChangedNameCount = 512

    /// The revision's entries; nil when it has none.
    let base: StoredLink?

    /// The changes.
    private(set) var edits = EntryEdits(limit: maximumChangedNameCount)

    /// The entries `base`, with no changes.
    init(on base: StoredLink?) {
        self.base = base
    }

    // MARK: - Finding

    /// What `name` stands for with the changes: the object it was set to or stood for before, a large value the
    /// transaction changed, or nothing.
    func change(of name: StoreName, in store: SharedStore) async throws(StoreFailure) -> EntryEdits.Change {
        if let change = edits.change(of: name) {
            return change
        }

        return try await store.value(of: name, in: base).map { .set($0) } ?? .removed
    }

    /// The large value `name` with the changes.
    func largeValue(of name: StoreName, in store: SharedStore) async throws(StoreFailure) -> LargeLookup {
        switch try await change(of: name, in: store) {
        case .draft(let draft):
            return .found(draft)
        case .set(let link):
            return link.isLargeValue ? .found(LargeDraft(of: try await store.largeValue(of: link))) : .other
        case .removed:
            return .absent
        }
    }

    // MARK: - Changing

    /// Has `change` become of `name`. The session with `hold` lets go of the large value that the transaction
    /// had there, if it had one.
    mutating func set(
        _ name: StoreName, to change: EntryEdits.Change, in store: SharedStore, for hold: SessionHold
    ) async throws(StoreFailure) -> StoreResult {
        let before = edits.change(of: name)

        guard edits.set(name, to: change) else {
            return .tooMany
        }

        if case .draft(let draft) = before {
            try await store.drop(draft, from: hold)
        }

        return .done
    }

    /// Has `newName` stand for what `name` does, and `name` for nothing: both, or neither when the transaction
    /// may not change as many names.
    mutating func rename(
        _ name: StoreName, to newName: StoreName, in store: SharedStore, for hold: SessionHold
    ) async throws(StoreFailure) -> StoreResult {
        let change = try await change(of: name, in: store)

        guard change != .removed else {
            return .noSuchValue
        }

        guard name != newName else {
            return .done
        }

        guard edits.admits([name, newName]) else {
            return .tooMany
        }

        _ = edits.remove(name)
        return try await set(newName, to: change, in: store, for: hold)
    }

    /// Notes that `name` stands for `draft`, which the store keeps already in place of the one before.
    ///
    /// - Precondition: ``edits`` admit the name.
    mutating func note(_ draft: LargeDraft, as name: StoreName) {
        guard edits.set(name, to: .draft(draft)) else {
            preconditionFailure("a large value was written that no name may stand for")
        }
    }
}
