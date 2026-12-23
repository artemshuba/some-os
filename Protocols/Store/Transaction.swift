import StoreFormat
import someOS

/// Changes to a collection that nobody else sees until they are committed, all at once.
///
/// It ends once, one way or the other: ``commit()`` consumes it, and one that is dropped is aborted,
/// since the storage domain finds its session closed. While it is open, no other transaction on the
/// collection starts.
public struct Transaction: ~Copyable, Sendable {
    /// The revision it started from; 0 when nothing was committed to the collection before it.
    public let base: UInt64

    /// The open session.
    private let session: Session

    /// The transaction from revision `base` that `session` collects.
    init(from base: UInt64, through session: consuming Session) {
        self.base = base
        self.session = session
    }

    /// The value of `key` with this transaction's changes, nil when it has none. The object is read into
    /// pages of `allowance`, which go back before this returns.
    public func read<Value: StoredValue>(
        _ key: Key<Value>,
        using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> Value? {
        try await session.value(of: key, using: allowance)
    }

    /// The value of `object`, which this transaction reached: a link of a value read through it, or one
    /// it stored. The object is read into pages of `allowance`, which go back before this returns.
    public func read<Value: StoredValue>(
        _ object: ObjectID<Value>,
        using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> Value {
        try await session.value(of: object, using: allowance)
    }

    /// How many bytes the large value of `key` has with this transaction's changes; nil when there is none.
    public func length(of key: LargeKey) async throws(StoreError) -> UInt64? {
        try await session.length(of: key)
    }

    /// The `count` bytes of the large value of `key` from `offset` on with this transaction's changes, or as
    /// many as it has. They are read into pages of `allowance`, which go back when what is returned does.
    ///
    /// - Throws: ``StoreError/noSuchValue``, and ``StoreError/outOfRange`` when `count` is more than
    ///   ``LargeKey/maximumTransferByteCount``.
    public func read(
        _ key: LargeKey,
        at offset: UInt64,
        count: Int,
        using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> LargeBytes {
        try await session.bytes(of: key, at: offset, count: count, using: allowance)
    }

    /// Stores `value` and returns its name, for another value of this transaction to link to. It is
    /// encoded into pages of `allowance`, which go back before this returns. An equal value that this
    /// transaction read or stored before takes no more room; nobody looks for one elsewhere in the store.
    ///
    /// Nothing refers to it until this transaction is committed with something that does.
    public mutating func put<Value: StoredValue>(
        _ value: Value,
        using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> ObjectID<Value> {
        let contents: ObjectContents

        do {
            contents = try ObjectContents(encoding: value)
        } catch {
            throw StoreError(error)
        }

        var buffer = try Session.buffer(of: contents.header.blockCount, from: allowance)
        buffer.withMutableBytes { contents.store(into: &$0) }

        guard let digest = try await session.ask(.put, buffer: buffer).digest else {
            throw .refused
        }

        return ObjectID(digest)
    }

    /// Stores `value` as the value of `key`. It is encoded into pages of `allowance`, which go back
    /// before this returns.
    public mutating func set<Value: StoredValue>(
        _ key: Key<Value>,
        to value: Value,
        using allowance: borrowing PageAllowance
    ) async throws(StoreError) {
        try await set(key, to: try await put(value, using: allowance))
    }

    /// Has `key` stand for `object`, which this transaction reached or stored.
    public mutating func set<Value: StoredValue>(
        _ key: Key<Value>,
        to object: ObjectID<Value>
    ) async throws(StoreError) {
        _ = try await session.ask(.set, name: key.name, digest: object.digest)
    }

    /// Removes the value of `key`. Earlier revisions keep it.
    public mutating func remove<Value: StoredValue>(_ key: Key<Value>) async throws(StoreError) {
        _ = try await session.ask(.remove, name: key.name)
    }

    /// Has `newKey` stand for what `key` does, in place of what it stood for before, and `key` for nothing. No
    /// revision ever has both, or neither.
    ///
    /// - Throws: ``StoreError/noSuchValue`` when there is no value of `key`.
    public mutating func rename<Value: StoredValue>(
        _ key: Key<Value>,
        to newKey: Key<Value>
    ) async throws(StoreError) {
        _ = try await session.ask(.rename, name: key.name, newName: newKey.name)
    }

    // MARK: - Large values

    /// Puts the first `count` bytes of `pages` into the large value of `key` from `offset` on, over what is
    /// there and past its end, and gives the pages back. When there is no such value and `offset` is 0, this
    /// makes one.
    ///
    /// They are stored at once, in room that is this transaction's alone, and are in the collection once it is
    /// committed. After ``StoreError/reclaiming(_:)`` the value is as it was, and the same may be asked again,
    /// with pages filled again: a refused call keeps them. After ``StoreError/cancelled`` the bytes may be there
    /// or not.
    ///
    /// - Throws: ``StoreError/outOfRange`` when `offset` is past the value's end, when `pages` hold fewer than
    ///   `count` bytes, or that is more than ``LargeKey/maximumTransferByteCount``.
    @discardableResult
    public mutating func write(
        _ key: LargeKey,
        at offset: UInt64,
        count: Int,
        from pages: consuming PageBuffer
    ) async throws(StoreError) -> PageBuffer {
        var reply = try await session.ask(
            .writeRun, name: key.name, run: ByteRun(at: offset, count: count), buffer: pages)

        guard let pages = reply.buffer.take() else {
            throw .damaged
        }

        return pages
    }

    /// Leaves the large value of `key` its first `byteCount` bytes alone.
    ///
    /// - Throws: ``StoreError/noSuchValue``, and ``StoreError/outOfRange`` when it has fewer.
    public mutating func truncate(_ key: LargeKey, to byteCount: UInt64) async throws(StoreError) {
        _ = try await session.ask(.truncate, name: key.name, run: ByteRun(at: byteCount, count: 0))
    }

    /// Removes the large value of `key`. Earlier revisions keep it.
    public mutating func remove(_ key: LargeKey) async throws(StoreError) {
        _ = try await session.ask(.remove, name: key.name)
    }

    /// Has `newKey` stand for the large value of `key`, as ``rename(_:to:)`` does. None of its bytes move.
    ///
    /// - Throws: ``StoreError/noSuchValue`` when there is none.
    public mutating func rename(_ key: LargeKey, to newKey: LargeKey) async throws(StoreError) {
        _ = try await session.ask(.rename, name: key.name, newName: newKey.name)
    }

    // MARK: - The whole collection

    /// Makes the collection hold what it held in `revision`: every entry of that revision, and no other.
    /// What this transaction changed before is gone; what it changes after is on top.
    ///
    /// It commits as any change does, as the next revision: history only grows, and the revisions
    /// between stay. Revision 0 is the empty collection.
    ///
    /// - Throws: ``StoreError/noSuchRevision`` when the collection did not come to it.
    public mutating func restore(revision: UInt64) async throws(StoreError) {
        _ = try await session.ask(.restore, revision: revision)
    }

    /// Makes the changes the collection's next revision, durably and all at once, and returns that
    /// revision to read.
    ///
    /// The revision is read through the transaction's own session, so nothing is left to fail once the
    /// commit is done.
    ///
    /// - Throws: ``StoreError/outcomeUnknown(base:)`` when the request was sent and its answer did not
    ///   come; after every other error the collection is as it was.
    public consuming func commit() async throws(StoreError) -> Snapshot {
        let reply = try await session.ask(.commit, unanswered: .outcomeUnknown(base: base))
        return Snapshot(of: reply.revision, through: session)
    }

    /// Commits as ``commit()`` does, and waits for room in `store`, which the transaction is of, as often as there
    /// is none yet. All that it stored stays meanwhile, where a client that starts over stores it again.
    ///
    /// - Throws: What ``commit()`` throws, but not ``StoreError/reclaiming(_:)``.
    public consuming func commit(waitingForRoomIn store: borrowing Store) async throws(StoreError) -> Snapshot {
        while true {
            do throws(StoreError) {
                let reply = try await session.ask(.commit, unanswered: .outcomeUnknown(base: base))
                return Snapshot(of: reply.revision, through: session)
            } catch {
                guard case .reclaiming(let ticket) = error else {
                    throw error
                }

                try await store.waitForSpace(ticket)
            }
        }
    }
}
