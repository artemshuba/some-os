import SiteFormat
import Store

/// Why the publisher refuses a client. The site is as it was.
enum PublisherRefusal {
    /// What the client sent is no publication.
    case transfer(PublicationRefusal)

    /// Another client's work is under way.
    case busy

    /// There is no store now, or it does not read or write.
    case unavailable

    /// The client sent nothing for too long, or took too long for all of it.
    case tooSlow

    /// The store has no room for the publication.
    case noSpace

    /// The site is at this revision and not at the one the client expects.
    case otherRevision(UInt64)

    /// There is no revision before the newest.
    case nothingBefore

    /// The site has no such revision, or keeps it no more.
    case noSuchRevision

    /// The revision to go back to holds no site that can be served.
    case notASite

    /// The store refused for another reason, which a correct publisher gives it none for.
    case refusedByStore

    /// The refusal in words, on one line.
    var reason: String {
        switch self {
        case .transfer(let refusal): Self.reason(for: refusal)
        case .busy: "busy with another client"
        case .unavailable: "the store is not available"
        case .tooSlow: "too slow"
        case .noSpace: "no space"
        case .otherRevision(let number): "the site is at revision \(number)"
        case .nothingBefore: "there is no revision to go back to"
        case .noSuchRevision: "no such revision"
        case .notASite: "that revision holds no site"
        case .refusedByStore: "the store refused the change"
        }
    }

    /// What the store's `error` means for a client. Not for the errors that leave something to do.
    init(_ error: StoreError) {
        switch error {
        case .busy, .tooMany: self = .busy
        case .full, .reclaiming: self = .noSpace
        case .noSuchRevision: self = .noSuchRevision
        case .closed, .cancelled, .damaged, .unavailable, .outOfResources, .outcomeUnknown: self = .unavailable
        case .readOnly, .notReached, .noSuchValue, .outOfRange, .tooLarge, .wrongSchema, .unsupportedVersion,
            .refused:
            self = .refusedByStore
        }
    }

    /// `refusal` in words. Files are counted from 1, in the order they were sent.
    private static func reason(for refusal: PublicationRefusal) -> String {
        switch refusal {
        case .notAPublication: "not a publication"
        case .damagedList: "the list of files is damaged"
        case .list(let error): reason(for: error)
        case .wrongContent(let index): "file \(index + 1) has other bytes than its digest says"
        case .trailingBytes: "more bytes than the publication has"
        case .cut: "the publication ended early"
        }
    }

    /// `error` in words.
    private static func reason(for error: PublishedListError) -> String {
        switch error {
        case .tooManyFiles: "more than \(PublishedList.maximumFileCount) files"
        case .tooLarge: "the paths and types take more than \(PublishedList.maximumByteCount) bytes"
        case .misplacedCarry(let index): "file \(index + 1) is carried"
        case .noIndex: "there is no \(PublishedList.indexPath)"
        case .badPath(let index): "file \(index + 1) has a path that no request can name"
        case .badType(let index): "file \(index + 1) has a bad media type"
        case .repeatedPath(let index): "file \(index + 1) has the path of an earlier one"
        case .wrongVersion(let index): "file \(index + 1) has the version of other bytes in its path"
        }
    }
}
