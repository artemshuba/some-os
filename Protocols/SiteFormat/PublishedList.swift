import StoreFormat

/// The files of one publication, checked: every path and type can be served, and there is an index.
public struct PublishedList: Equatable, Sendable {
    /// The most files of one publication. A transaction of the store changes at most 512 names, and one that
    /// replaces a whole site needs three for each file and one for the manifest: it writes the new files, and
    /// removes those of the publication before that name no version and those which that one carried.
    public static let maximumFileCount = 170

    /// The most bytes the files take in a manifest: less than half of what an object holds, so that a
    /// publication always has room for the files it carries from the one before.
    public static let maximumByteCount = 32_000

    /// The path of the file a request for the root gets.
    public static let indexPath = "/index.html"

    /// The files, in the order their bytes come.
    public let files: [SiteFile]

    /// The SHA-256 of the list as it was sent: what tells one publication from another.
    public let digest: Digest

    /// How many bytes all the files have.
    public var byteCount: UInt64 {
        files.reduce(0) { sum, file in
            let (total, overflows) = sum.addingReportingOverflow(file.byteCount)
            return overflows ? .max : total
        }
    }

    /// The list of `files`, which was sent as bytes with the SHA-256 `digest`.
    ///
    /// - Throws: What is wrong with the first file that is.
    public init(_ files: [SiteFile], digest: Digest) throws(PublishedListError) {
        try Self.check(files, allowingCarried: false)
        self.files = files
        self.digest = digest
    }

    /// Checks the paths together, but counts each generation against its own budget. Only a
    /// stored manifest may append versioned files carried from the previous publication.
    static func check(_ files: [SiteFile], allowingCarried: Bool) throws(PublishedListError) {
        let split = files.firstIndex { $0.isCarried } ?? files.endIndex
        if !allowingCarried, split != files.endIndex {
            throw .misplacedCarry(split)
        }

        for generation in [files[..<split], files[split...]] {
            guard generation.count <= maximumFileCount else {
                throw .tooManyFiles
            }

            guard generation.reduce(0, { $0 + $1.encodedByteCount }) <= maximumByteCount else {
                throw .tooLarge
            }
        }

        for (index, file) in files.enumerated() {
            guard SiteSyntax.isPath(file.path) else {
                throw .badPath(index)
            }

            guard SiteSyntax.isMediaType(file.type) else {
                throw .badType(index)
            }

            if index >= split, !file.isCarried || !file.isVersioned {
                throw .misplacedCarry(index)
            }

            guard file.hasTrueVersion else {
                throw .wrongVersion(index)
            }

            guard !files[..<index].contains(where: { $0.path == file.path }) else {
                throw .repeatedPath(index)
            }
        }

        guard files[..<split].contains(where: { $0.path.elementsEqual(indexPath.utf8) }) else {
            throw .noIndex
        }
    }
}
