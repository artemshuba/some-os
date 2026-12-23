import StoreFormat

/// What the publisher tells a client in the end, as one line. `Tools/publish-site.py` reads it.
enum PublisherAnswer {
    /// The change is the site's newest revision, of this number.
    case published(UInt64)

    /// The site is at this revision, which the publication with this digest made.
    case current(UInt64, publication: Digest)

    /// The site is at this revision, whose manifest cannot be read.
    case unreadable(UInt64)

    /// Nothing was published yet.
    case empty

    /// Nothing changed, but the store made room meanwhile: the client may send the same again.
    case retry

    /// The store went away in the middle of the commit, which started from this revision: the site is still at
    /// it, or at the new one. The state tells.
    case unknown(base: UInt64)

    /// Nothing changed.
    case refused(PublisherRefusal)

    /// The line, with its end.
    var line: [UInt8] {
        let text =
            switch self {
            case .published(let number): "published \(number)"
            case .current(let number, let publication): "current \(number) \(publication.hexadecimal)"
            case .unreadable(let number): "current \(number) unreadable"
            case .empty: "current 0"
            case .retry: "retry"
            case .unknown(let base): "unknown \(base)"
            case .refused(let refusal): "refused: \(refusal.reason)"
            }

        return Array(text.utf8) + [0x0A]
    }
}
