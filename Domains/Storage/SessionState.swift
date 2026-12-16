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

    /// The collection.
    let collection: StoreName

    /// Whether the session is a transaction still open.
    private(set) var isWriting: Bool

    /// Whether the collection keeps its older revisions, as the client's right says.
    private let keepsHistory: Bool

    /// The entries of the revision the session is on, with the transaction's changes.
    private var entries: SessionEntries

    /// What keeps them, and all the session was shown, from being freed.
    private(set) var hold: SessionHold

    /// How many objects it was shown before it came to ``entries``.
    private var earlierKnownCount = 0

    /// How many blocks the transaction stored objects in.
    private var objectBlockCount = 0

    /// The objects the session was shown.
    private var known = KnownObjects(limit: maximumKnownCount)

    /// How many blocks the transaction has to store again when it starts anew.
    var storedBlockCount: Int { objectBlockCount + entries.edits.draftBlockCount }

    /// A session on `opened`, a revision of the collection that `client` has the right to; a transaction
    /// when `isWriting` is true.
    init(on opened: OpenedRevision, for client: borrowing StoreClient, isWriting: Bool) {
        collection = client.collection
        keepsHistory = client.keepsHistory
        entries = SessionEntries(on: opened.entries)
        hold = opened.hold
        self.isWriting = isWriting
    }

    /// Does what `request` asks, with `store`, and returns the answer. An answer that refuses has no
    /// buffer: whatever was in the request's goes with it.
    mutating func answer(
        _ request: inout SessionRequest, from store: SharedStore
    ) async throws(StoreFailure) -> SessionReply {
        switch request.operation {
        case .put, .set, .remove, .rename, .writeRun, .truncate, .restore, .commit:
            guard isWriting else {
                return SessionReply(.readOnly)
            }
        case .find, .measure, .read, .length, .readRun:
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
            return try await set(request.name, to: request.digest, in: store)
        case .remove:
            return try await remove(request.name, in: store)
        case .rename:
            return try await rename(request.name, to: request.newName, in: store)
        case .length:
            return try await length(of: request.name, in: store)
        case .readRun:
            return try await read(request.run, of: request.name, into: request.buffer.take(), from: store)
        case .writeRun:
            return try await write(request.buffer.take(), at: request.run, to: request.name, in: store)
        case .truncate:
            return try await truncate(request.name, to: request.run?.offset, in: store)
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

        let found: StoredLink

        switch try await entries.change(of: name, in: store) {
        case .set(let link):
            found = link
        case .draft:
            return SessionReply(.wrongSchema)
        case .removed:
            return SessionReply(.done)
        }

        // The object of a large value is the store's own: no client is shown it, or a link in it.
        guard !found.isLargeValue else {
            return SessionReply(.wrongSchema)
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
            objectBlockCount += stored.link.blockCount
        }

        guard known.admit([stored.link]) else {
            return SessionReply(.tooMany)
        }

        return SessionReply(.done, digest: digest, giving: stored.takeBuffer().takePages())
    }

    /// Has the entry `name` stand for the object of `digest`, if the transaction was shown it.
    private mutating func set(
        _ name: StoreName?, to digest: Digest?, in store: SharedStore
    ) async throws(StoreFailure) -> SessionReply {
        guard let name, let digest else {
            return SessionReply(.refused)
        }

        guard let link = known[digest] else {
            return SessionReply(.notReached)
        }

        return SessionReply(try await entries.set(name, to: .set(link), in: store, for: hold))
    }

    /// Removes the entry `name`.
    private mutating func remove(
        _ name: StoreName?, in store: SharedStore
    ) async throws(StoreFailure) -> SessionReply {
        guard let name else {
            return SessionReply(.refused)
        }

        return SessionReply(try await entries.set(name, to: .removed, in: store, for: hold))
    }

    /// Has the entry `newName` stand for what the entry `name` does, and removes that one.
    private mutating func rename(
        _ name: StoreName?, to newName: StoreName?, in store: SharedStore
    ) async throws(StoreFailure) -> SessionReply {
        guard let name, let newName else {
            return SessionReply(.refused)
        }

        return SessionReply(try await entries.rename(name, to: newName, in: store, for: hold))
    }

    // MARK: - Large values

    /// How many bytes the large value `name` has.
    private func length(of name: StoreName?, in store: SharedStore) async throws(StoreFailure) -> SessionReply {
        guard let name else {
            return SessionReply(.refused)
        }

        switch try await entries.largeValue(of: name, in: store) {
        case .found(let draft):
            return SessionReply(.done, byteCount: draft.value.byteCount)
        case .absent:
            return SessionReply(.done)
        case .other:
            return SessionReply(.wrongSchema)
        }
    }

    /// Reads the bytes `run` of the large value `name` into `pages`. The session is shown no object by that, so
    /// it may read as many bytes as there are.
    private func read(
        _ run: ByteRun?, of name: StoreName?, into pages: consuming PageBuffer?, from store: SharedStore
    ) async throws(StoreFailure) -> SessionReply {
        guard let run, let name, let pages = pages.take() else {
            return SessionReply(.refused)
        }

        switch try await entries.largeValue(of: name, in: store) {
        case .found(let draft):
            let filled = try await store.read(run, of: draft.value, into: DiskBuffer(pages))
            let count = draft.value.readableByteCount(run.count, at: run.offset)
            return SessionReply(.done, byteCount: UInt64(count), giving: filled.takePages())
        case .absent:
            return SessionReply(.noSuchValue)
        case .other:
            return SessionReply(.wrongSchema)
        }
    }

    /// Puts the first bytes of `pages` into the large value `name` where `run` says, or into a new one.
    private mutating func write(
        _ pages: consuming PageBuffer?, at run: ByteRun?, to name: StoreName?, in store: SharedStore
    ) async throws(StoreFailure) -> SessionReply {
        guard let run, let name, let pages = pages.take() else {
            return SessionReply(.refused)
        }

        let draft: LargeDraft

        switch try await entries.largeValue(of: name, in: store) {
        case .found(let found):
            draft = found
        case .absent:
            draft = LargeDraft(of: .empty)
        case .other:
            return SessionReply(.wrongSchema)
        }

        // Before anything is written: what no name stands for afterwards would be lost room.
        guard entries.edits.admits([name]) else {
            return SessionReply(.tooMany)
        }

        let buffer = DiskBuffer(pages)
        let written = try await store.write(buffer, at: run, to: draft, in: hold)
        entries.note(written, as: name)
        return SessionReply(.done, byteCount: written.value.byteCount, giving: buffer.takePages())
    }

    /// Leaves the large value `name` its first `byteCount` bytes alone.
    private mutating func truncate(
        _ name: StoreName?, to byteCount: UInt64?, in store: SharedStore
    ) async throws(StoreFailure) -> SessionReply {
        guard let name, let byteCount else {
            return SessionReply(.refused)
        }

        switch try await entries.largeValue(of: name, in: store) {
        case .found(let draft):
            guard entries.edits.admits([name]) else {
                return SessionReply(.tooMany)
            }

            let cut = try await store.truncate(draft, to: byteCount, in: hold)
            entries.note(cut, as: name)
            return SessionReply(.done, byteCount: byteCount)
        case .absent:
            return SessionReply(.noSuchValue)
        case .other:
            return SessionReply(.wrongSchema)
        }
    }

    // MARK: - Revisions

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
            entries.edits, onto: entries.base, of: collection, keepsHistory: keepsHistory, in: hold,
            keeping: shownEntries)
        go(to: committed)
        isWriting = false
        return SessionReply(.done, revision: committed.number)
    }

    /// The entries the session is on, when it was shown something since it came to them: it may still read
    /// that when it is on others.
    private var shownEntries: StoredLink? { known.count > earlierKnownCount ? entries.base : nil }

    /// Has the session be on `opened`, with no changes.
    private mutating func go(to opened: OpenedRevision) {
        entries = SessionEntries(on: opened.entries)
        hold = opened.hold
        earlierKnownCount = known.count
    }
}
