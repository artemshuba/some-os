import StoreFormat

/// What one revision of the site holds: every file it serves. The bytes of each are in an entry of their
/// own (``SiteFile/contentName``), in the same revision.
///
/// Beside the files of its own publication it carries the versioned files of the one before. A page that a
/// client got just before an update so still finds what it refers to.
public struct SiteManifest: Equatable, StoredValue {
    public static var schema: Schema { Schema(name: "site.manifest", version: 1) }

    /// The collection the revisions of a site are published in.
    public static var collection: StoreName { "site" }

    /// The entry of the collection that holds it.
    public static var entryName: StoreName { "manifest" }

    /// The SHA-256 of the list that was published: what tells one publication from another.
    public let publication: Digest

    /// Every file: those published, in their order, then those carried.
    public let files: [SiteFile]

    /// What to serve once `list` is published over `base`, the manifest before; nil when there is none.
    public init(publishing list: PublishedList, after base: SiteManifest?) {
        let carried = (base?.files ?? []).filter { file in
            file.isVersioned && !file.isCarried && !list.files.contains { $0.path == file.path }
        }

        publication = list.digest
        files = list.files + carried.map { $0.carried() }
    }

    public init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        guard version == Self.schema.version else {
            throw .unsupportedVersion
        }

        publication = try Self.readDigest(from: &decoder)
        let count = try decoder.readInteger(as: UInt32.self)
        guard count <= 2 * PublishedList.maximumFileCount else {
            throw .damaged
        }

        var files: [SiteFile] = []

        for _ in 0..<count {
            let file = SiteFile(
                path: try decoder.readBytes(), type: try decoder.readBytes(), byteCount: try decoder.readInteger(),
                digest: try Self.readDigest(from: &decoder), isCarried: try decoder.readBool())

            files.append(file)
        }

        do throws(PublishedListError) {
            try PublishedList.check(files, allowingCarried: true)
        } catch {
            throw .damaged
        }

        self.files = files
    }

    /// The next digest, which is a run of bytes and no link.
    private static func readDigest(from decoder: inout ObjectDecoder) throws(ObjectError) -> Digest {
        let bytes = try decoder.readBytes()

        guard bytes.count == Digest.byteCount else {
            throw .damaged
        }

        return Digest(in: bytes.span, at: 0)
    }

    /// Writes `digest` as a run of bytes.
    private static func write(_ digest: Digest, to encoder: inout ObjectEncoder) {
        var bytes = [UInt8](repeating: 0, count: Digest.byteCount)
        var span = bytes.mutableSpan
        digest.store(into: &span, at: 0)
        encoder.write(bytes)
    }

    /// The file at `path`, a request's path without its query; nil when there is none. The root is the index.
    public func file(at path: [UInt8]) -> SiteFile? {
        let wanted = path == [SiteSyntax.slash] ? Array(PublishedList.indexPath.utf8) : path
        return files.first { $0.path == wanted }
    }

    public func encode(into encoder: inout ObjectEncoder) {
        Self.write(publication, to: &encoder)
        encoder.write(UInt32(truncatingIfNeeded: files.count))

        for file in files {
            encoder.write(file.path)
            encoder.write(file.type)
            encoder.write(file.byteCount)
            Self.write(file.digest, to: &encoder)
            encoder.write(file.isCarried)
        }
    }
}
