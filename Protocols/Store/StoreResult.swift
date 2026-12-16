import SwiftOS

/// How the storage domain answered a request. Every result but ``done`` says that nothing was changed.
public enum StoreResult: UInt8, Transferable, BitwiseCopyable {
    /// Done.
    case done

    /// Another transaction on the collection is open.
    case busy

    /// The client, or the session, may only read.
    case readOnly

    /// The session was not shown the object: not under a name, not as a link of one it read, not as
    /// one it stored.
    case notReached

    /// The collection has no such revision.
    case noSuchRevision

    /// The session's entries have no such name.
    case noSuchValue

    /// The entry holds bytes and was asked for as a typed value, or the other way round.
    case wrongSchema

    /// The bytes asked for are not the large value's, or more than one request moves.
    case outOfRange

    /// The store has no room left, and making room would give none.
    case full

    /// The store has no room left now, and the storage domain is making some. The answer has a ticket to
    /// wait with.
    case reclaiming

    /// A limit was reached: of sessions, of the names one transaction changes, of what one session was shown,
    /// or of the store's collections.
    case tooMany

    /// The request is none the storage domain serves: something it needs is missing, its buffer is not
    /// one object's, the object has a schema of the store's own, or the client's right says of the
    /// collection's history what its first commit did not.
    case refused

    /// The object's bytes are not the ones that were stored.
    case damaged

    /// The disk did not read or write, or the storage domain had no memory or capability left for it.
    case unavailable
}
