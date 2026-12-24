/// Why a list of files is no site. What names a file gives its place in the list, from 0.
public enum PublishedListError: Error, Equatable, Sendable {
    /// There are more than ``PublishedList/maximumFileCount``.
    case tooManyFiles

    /// The files' paths and types take more room than a manifest has for them.
    case tooLarge

    /// A carried file is outside the versioned suffix of a stored manifest.
    case misplacedCarry(Int)

    /// No file is at `/index.html`, which a request for the root gets.
    case noIndex

    /// A path that no request could name, or that is longer than the longest.
    case badPath(Int)

    /// A media type that cannot stand in the head of a response.
    case badType(Int)

    /// A path that an earlier file has.
    case repeatedPath(Int)

    /// A versioned path that does not start with the digest of its file.
    case wrongVersion(Int)
}
