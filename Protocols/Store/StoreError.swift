import StoreFormat
import SwiftOS

/// Why a store did not do what a client asked. Nothing was changed, except as ``outcomeUnknown(base:)``
/// says.
public enum StoreError: Error, Equatable, Sendable {
    /// The storage domain is gone, or went before it answered.
    case closed

    /// The client's task was cancelled while it waited.
    case cancelled

    /// Only from a commit: the answer did not come, because the storage domain went or the task was
    /// cancelled, and the commit may have been done or not. `base` is the revision the transaction
    /// started from.
    ///
    /// A new transaction tells: ``Store/begin()`` waits until the old one is over. While the client is
    /// the collection's only writer, the commit was done exactly when the new transaction's base is past
    /// `base`.
    case outcomeUnknown(base: UInt64)

    /// Another transaction on the collection is open.
    case busy

    /// The client may only read the collection.
    case readOnly

    /// The client never reached this object through this session: knowing its digest is no right to it.
    case notReached

    /// The collection has no such revision: it did not come to it yet, or keeps no history.
    case noSuchRevision

    /// There is no value of that key to read a part of, to cut off or to rename.
    case noSuchValue

    /// The bytes asked for are not the large value's: a write starts past its end, or it would be cut off there.
    /// Or they are more than one call moves, or than the pages given hold.
    case outOfRange

    /// The store has no room left, and making room would give none, unless something is removed or a
    /// snapshot is let go.
    case full

    /// The store has no room left now, and the storage domain is making some. ``Store/waitForSpace(_:)``
    /// waits for it with the ticket, and what was refused may then be asked again. A refused commit ended
    /// its transaction; any other refusal leaves it open as it was.
    case reclaiming(SpaceTicket)

    /// A limit was reached: of sessions, of the names one transaction changes, of what one session was shown,
    /// or of the store's collections.
    case tooMany

    /// The value's object would be larger than an object may be, or have more links.
    case tooLarge

    /// The object holds a value of another type, or the entry bytes in place of a value, or the other way round.
    case wrongSchema

    /// The object's type is the one asked for, in a version the program does not read.
    case unsupportedVersion

    /// The bytes are not the ones stored, or no value of the type asked for.
    case damaged

    /// The storage domain does not serve such a request: the value's schema has a name of the store's
    /// own, or the right to the collection says of its history what its first commit did not.
    case refused

    /// The store's disk did not read or write, or the storage domain had no memory left for it.
    case unavailable

    /// The client's own domain has no pages left in the allowance it gave, or no capability left to
    /// make.
    case outOfResources

    /// What the storage domain's refusal `result` means to the client, with the ticket it gave, if it did;
    /// nil when it did what was asked.
    init?(_ result: StoreResult, waitingWith ticket: SpaceTicket? = nil) {
        switch result {
        case .done: return nil
        case .busy: self = .busy
        case .readOnly: self = .readOnly
        case .notReached: self = .notReached
        case .noSuchRevision: self = .noSuchRevision
        case .noSuchValue: self = .noSuchValue
        case .wrongSchema: self = .wrongSchema
        case .outOfRange: self = .outOfRange
        case .full: self = .full
        case .reclaiming: self = ticket.map { .reclaiming($0) } ?? .full
        case .tooMany: self = .tooMany
        case .refused: self = .refused
        case .damaged: self = .damaged
        case .unavailable: self = .unavailable
        }
    }

    /// What `error` means, from a channel to the storage domain.
    init(_ error: ChannelError) {
        switch error {
        case .closed: self = .closed
        case .cancelled: self = .cancelled
        case .outOfSlots, .invalidCapacity: self = .outOfResources
        }
    }

    /// What `error` means, from an object or a value.
    init(_ error: ObjectError) {
        switch error {
        case .damaged: self = .damaged
        case .wrongSchema: self = .wrongSchema
        case .unsupportedVersion: self = .unsupportedVersion
        case .tooLarge, .tooManyLinks: self = .tooLarge
        }
    }
}
