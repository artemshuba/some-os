import Store
import StoreFormat
import SwiftOS

/// What the storage domain knows of one session: the entries it reads, what it changed in them, whether
/// it may, and which objects it was shown. And what it answers to each request.
///
/// A digest alone opens nothing. A session reads, and links to, only what it reached from its own
/// entries or stored itself.
struct SessionState: Sendable {
    /// The most objects a session may be shown: what it costs the storage domain is bounded.
    private static let maximumKnownCount = 256

    /// The most names one transaction changes, for the same reason. A collection may have many more.
    private static let maximumChangedNameCount = 512

    /// The collection.
    let collection: StoreName

    /// Whether the session is a transaction still open.
    private(set) var isWriting: Bool

    /// Whether the collection keeps its older revisions, as the client's right says.
    private let keepsHistory: Bool

    /// The entries of the revision the session is on.
    private var entries: StoredLink?

    /// What keeps those, and all the session was shown, from being freed.
    private(set) var hold: SessionHold

    /// How many objects it was shown before it came to ``entries``.
    private var earlierKnownCount = 0

    /// How many blocks the transaction stored objects in.
    private(set) var storedBlockCount = 0

    /// What the transaction changed in the entries.
    private var edits = EntryEdits(limit: maximumChangedNameCount)

    /// The objects the session was shown.
    private var known = KnownObjects(limit: maximumKnownCount)

    /// A session on `opened`, a revision of the collection that `client` has the right to; a transaction
    /// when `isWriting` is true.
    init(on opened: OpenedRevision, for client: borrowing StoreClient, isWriting: Bool) {
        collection = client.collection
        keepsHistory = client.keepsHistory
        entries = opened.entries
        hold = opened.hold
        self.isWriting = isWriting
    }

    /// Does what `request` asks, with `store`, and returns the answer. An answer that refuses has no
    /// buffer: whatever was in the request's goes with it.
    mutating func answer(
        _ request: inout SessionRequest, from store: SharedStore
    ) async throws(StoreFailure) -> SessionReply {
        switch request.operation {
        case .put, .set, .remove, .restore, .commit:
            guard isWriting else {
                return SessionReply(.readOnly)
            }
        case .find, .measure, .read:
            break
        }

        switch request.operation {
        case .find:
            return try await find(request.name, in: store)
        case .measure:
            return measure(request.digest)
        case .read:
            return try await read(request.digest, into: request.buffer.take(), from: store)
        case .put:
            return try await put(request.buffer.take(), to: store)
        case .set:
            return set(request.name, to: request.digest)
        case .remove:
            return remove(request.name)
        case .restore:
            return try await restore(request.revision, from: store)
        case .commit:
            return try await commit(to: store)
        }
    }

    // MARK: - Reading

    /// The object the entry `name` stands for, with the transaction's changes, which the session has now
    /// been shown.
    private mutating func find(_ name: StoreName?, in store: SharedStore) async throws(StoreFailure) -> SessionReply {
        guard let name else {
            return SessionReply(.refused)
        }

        let found: StoredLink?

        switch edits.change(of: name) {
        case .set(let link):
            found = link
        case .removed:
            found = nil
        case nil:
            found = try await store.value(of: name, in: entries)
        }

        guard let found else {
            return SessionReply(.done)
        }

        guard known.admit([found]) else {
            return SessionReply(.tooMany)
        }

        return SessionReply(.done, digest: found.digest, blockCount: found.blockCount)
    }

    /// How large the object of `digest` is, if the session was shown it.
    private func measure(_ digest: Digest?) -> SessionReply {
        guard let digest else {
            return SessionReply(.refused)
        }

        guard let link = known[digest] else {
            return SessionReply(.notReached)
        }

        return SessionReply(.done, digest: digest, blockCount: link.blockCount)
    }

    /// Reads the object of `digest` into `pages`, if the session was shown it. It has then been shown the
    /// object's links too, all of them: an object with more than there is room for stays unread.
    private mutating func read(
        _ digest: Digest?, into pages: consuming PageBuffer?, from store: SharedStore
    ) async throws(StoreFailure) -> SessionReply {
        guard let digest, let pages = pages.take() else {
            return SessionReply(.refused)
        }

        guard let link = known[digest] else {
            return SessionReply(.notReached)
        }

        let buffer = DiskBuffer(pages)

        guard buffer.blockCount == link.blockCount else {
            return SessionReply(.refused)
        }

        let read = try await store.read(link, into: buffer)

        guard known.admit(read.links) else {
            return SessionReply(.tooMany)
        }

        return SessionReply(.done, digest: digest, giving: read.takeBuffer().takePages())
    }

    // MARK: - Writing

    /// Stores the object in `pages`, for a transaction that was shown every object it links to. The
    /// session has then been shown it.
    private mutating func put(
        _ pages: consuming PageBuffer?, to store: SharedStore
    ) async throws(StoreFailure) -> SessionReply {
        guard let pages = pages.take() else {
            return SessionReply(.refused)
        }

        let object = try ClientObject(DiskBuffer(pages))

        // Before anything is written: what the session cannot name afterwards would be lost room.
        guard !known.isFull || known[object.digest] != nil else {
            return SessionReply(.tooMany)
        }

        // The store takes no link to what is not known. Without that a client could store an object that
        // links to a digest it guessed, read it, and so be shown what it guessed.
        let stored = try await store.put(object, knowing: known, in: hold)
        let digest = stored.link.digest

        if known[digest] == nil {
            storedBlockCount += stored.link.blockCount
        }

        guard known.admit([stored.link]) else {
            return SessionReply(.tooMany)
        }

        return SessionReply(.done, digest: digest, giving: stored.takeBuffer().takePages())
    }

    /// Has the entry `name` stand for the object of `digest`, if the transaction was shown it.
    private mutating func set(_ name: StoreName?, to digest: Digest?) -> SessionReply {
        guard let name, let digest else {
            return SessionReply(.refused)
        }

        guard let link = known[digest] else {
            return SessionReply(.notReached)
        }

        return SessionReply(edits.set(name, to: link) ? .done : .tooMany)
    }

    /// Removes the entry `name`.
    private mutating func remove(_ name: StoreName?) -> SessionReply {
        guard let name else {
            return SessionReply(.refused)
        }

        return SessionReply(edits.remove(name) ? .done : .tooMany)
    }

    /// Has the transaction's entries be those of `revision`, without the changes so far. It is shown none of
    /// their objects by that, and keeps the ones it was shown before.
    private mutating func restore(
        _ revision: UInt64?, from store: SharedStore
    ) async throws(StoreFailure) -> SessionReply {
        guard let revision else {
            return SessionReply(.refused)
        }

        go(to: try await store.move(hold, to: revision, of: collection, keeping: shownEntries))
        return SessionReply(.done)
    }

    /// Makes the transaction's entries the collection's next revision; the session reads it from then on.
    ///
    /// - Throws: ``StoreFailure/ended`` when nobody knows whether it was done.
    private mutating func commit(to store: SharedStore) async throws(StoreFailure) -> SessionReply {
        let committed = try await store.commit(
            edits, onto: entries, of: collection, keepsHistory: keepsHistory, in: hold, keeping: shownEntries)
        go(to: committed)
        isWriting = false
        return SessionReply(.done, revision: committed.number)
    }

    /// The entries the session is on, when it was shown something since it came to them: it may still read
    /// that when it is on others.
    private var shownEntries: StoredLink? { known.count > earlierKnownCount ? entries : nil }

    /// Has the session be on `opened`, with no changes.
    private mutating func go(to opened: OpenedRevision) {
        entries = opened.entries
        hold = opened.hold
        edits = EntryEdits(limit: Self.maximumChangedNameCount)
        earlierKnownCount = known.count
    }
}
