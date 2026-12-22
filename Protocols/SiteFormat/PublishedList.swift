import StoreFormat

/// The files of one publication, checked: every path and type can be served, and there is an index.
public struct PublishedList: Equatable, Sendable {
    /// The most files of one publication.
    public static let maximumFileCount = 256

    /// The most bytes the files take in a manifest: less than half of what an object holds, so that a
    /// publication always has room for the files it carries from the one before.
    public static let maximumByteCount = 32_000

    /// The path of the file a request for the root gets.
    public static let indexPath = "/index.html"

    /// The files, in the order their bytes come.
    public let files: [SiteFile]

    /// The SHA-256 of the list as it was sent: what tells one publication from another.
    public let digest: Digest

    /// The list of `files`, which was sent as bytes with the SHA-256 `digest`.
    ///
    /// - Throws: What is wrong with the first file that is.
    public init(_ files: [SiteFile], digest: Digest) throws(PublishedListError) {
        guard files.count <= Self.maximumFileCount else {
            throw .tooManyFiles
        }

        guard files.reduce(0, { $0 + $1.encodedByteCount }) <= Self.maximumByteCount else {
            throw .tooLarge
        }

        for (index, file) in files.enumerated() {
            guard SiteSyntax.isPath(file.path) else {
                throw .badPath(index)
            }

            guard SiteSyntax.isMediaType(file.type) else {
                throw .badType(index)
            }

            guard file.hasTrueVersion else {
                throw .wrongVersion(index)
            }

            guard !files[..<index].contains(where: { $0.path == file.path }) else {
                throw .repeatedPath(index)
            }
        }

        guard files.contains(where: { $0.path.elementsEqual(Self.indexPath.utf8) }) else {
            throw .noIndex
        }

        self.files = files
        self.digest = digest
    }
}
