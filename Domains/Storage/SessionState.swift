import StoreFormat

/// What the storage domain knows of one session: the entries it reads, whether it may change them,
/// and which objects it was shown.
///
/// A digest alone opens nothing. A session reads, and links to, only what it reached from its own
/// entries or stored itself.
struct SessionState: Sendable {
    /// The most objects a session may be shown: what it costs the storage domain is bounded.
    static let maximumAdmittedCount = 256

    /// The collection.
    let collection: StoreName

    /// Whether the session is a transaction still open.
    private(set) var isWriting: Bool

    /// The entries, with the transaction's changes.
    private(set) var entries: Directory

    /// The objects the session was shown.
    private var admitted: Set<Digest> = []

    /// A session on `entries` of `collection`, a transaction when `isWriting` is true.
    init(collection: StoreName, entries: Directory, isWriting: Bool) {
        self.collection = collection
        self.entries = entries
        self.isWriting = isWriting
    }

    /// Whether the session was shown the object of `digest`.
    func reached(_ digest: Digest) -> Bool {
        admitted.contains(digest)
    }

    /// Notes that the session was shown the object of `digest`; returns false when it was shown as many
    /// as it may, and this one is new.
    mutating func admit(_ digest: Digest) -> Bool {
        guard !admitted.contains(digest) else {
            return true
        }

        guard admitted.count < Self.maximumAdmittedCount else {
            return false
        }

        admitted.insert(digest)
        return true
    }

    /// Has `name` stand for the object of `digest`; returns false when the collection has as many
    /// entries as it may, and this one is new.
    mutating func set(_ name: StoreName, to digest: Digest) -> Bool {
        guard entries[name] != nil || entries.entries.count < Directory.maximumEntryCount else {
            return false
        }

        entries[name] = digest
        return true
    }

    /// Removes the entry `name`.
    mutating func remove(_ name: StoreName) {
        entries[name] = nil
    }

    /// Has the entries be `entries`, those of an earlier revision.
    mutating func restore(_ entries: Directory) {
        self.entries = entries
    }

    /// Notes that the changes were committed: the session only reads from now on.
    mutating func finishWriting() {
        isWriting = false
    }
}
