/// Why a store could not be opened, or did not do what it was asked.
public enum StoreFailure: Error, Equatable, Sendable {
    /// What is under the store did not read, write or flush, or had no memory for it.
    case medium

    /// The medium gave back other bytes than the ones it was just given: it does not keep them, and is
    /// no place for a store.
    case notKept

    /// The medium has fewer blocks than any store.
    case tooSmall

    /// The store is of a format this program does not know. It may hold data, so it is left alone.
    case unsupportedFormat

    /// The medium holds neither a store nor the mark of a fresh one that this program may format. It may
    /// hold data, so it is left alone.
    case notProvisioned

    /// The store was made for an extent of `blockCount` blocks, and this is another: its second copies lie
    /// elsewhere.
    case otherExtent(blockCount: Int)

    /// Block `block` does not hold what the store says it does. The store may hold data, so it is left
    /// alone.
    case damaged(block: Int)

    /// The store has no room for it, and would have with `needing` blocks free in all. Nothing was changed.
    case full(needing: Int)

    /// The bytes asked for are not a large value's, or more than one call reads or writes. Nothing was changed.
    case outOfRange

    /// The store holds no object of that digest.
    case absent

    /// The collection has no such revision: it did not come to it yet.
    case noSuchRevision

    /// The collection was made to keep its history, or not to, and the commit asks for the other.
    case otherPolicy

    /// The bytes given are no object, a value cannot be one, or an object does not hold the value asked
    /// for. Nothing was changed.
    case refused(ObjectError)

    /// An earlier commit failed while it was being published, so the medium may hold it or the one
    /// before. Only opening the store again tells which, and the engine that failed takes nothing more.
    case ended
}
