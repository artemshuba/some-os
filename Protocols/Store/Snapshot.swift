import StoreFormat
import SwiftOS

/// The right to read one revision of a collection, which never changes.
///
/// A capability: it may be sent to another domain, which then reads this revision and no other.
/// Dropping it ends its session.
public struct Snapshot: ~Copyable, Transferable {
    /// Which revision it is; 0 when nothing was committed to the collection before it.
    public let revision: UInt64

    /// The open session.
    private let session: Session

    /// The snapshot of `revision` that `session` reads.
    init(of revision: UInt64, through session: consuming Session) {
        self.revision = revision
        self.session = session
    }

    /// A snapshot carries the capability of its session.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { snapshot, visit in
            Sender<SessionRequest>.transferWitness.visitSlots(snapshot.session.requests, visit)
        }
    }

    /// The value of `key` in this revision, nil when it has none. The object is read into pages of
    /// `allowance`, which go back before this returns.
    public func read<Value: StoredValue>(
        _ key: Key<Value>,
        using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> Value? {
        try await session.value(of: key, using: allowance)
    }

    /// The value of `object`, which this snapshot reached: a link of a value read through it. The object
    /// is read into pages of `allowance`, which go back before this returns.
    public func read<Value: StoredValue>(
        _ object: ObjectID<Value>,
        using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> Value {
        try await session.value(of: object, using: allowance)
    }

    /// How many bytes the large value of `key` has in this revision; nil when there is none.
    public func length(of key: LargeKey) async throws(StoreError) -> UInt64? {
        try await session.length(of: key)
    }

    /// The `count` bytes of the large value of `key` from `offset` on in this revision, or as many as it has. They
    /// are read into pages of `allowance`, which go back when what is returned does.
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
}
