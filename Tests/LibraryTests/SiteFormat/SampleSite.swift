import SiteFormat
import StoreFormat

/// Files for the tests, and the bytes of requests that list them, put together without the parser's code.
struct SampleSite {
    /// A site of an index and a versioned style sheet.
    static let small = SampleSite([
        File("/index.html", "text/html", "<p>one</p>"), File(versioned: "/a.css", "text/css", "p{}"),
    ])

    /// One file with its bytes.
    struct File {
        let path: String
        let type: String
        let content: [UInt8]

        /// What the list says of it.
        var listed: SiteFile {
            SiteFile(
                path: Array(path.utf8), type: Array(type.utf8), byteCount: UInt64(content.count),
                digest: SHA256.digest(of: content.span))
        }

        init(_ path: String, _ type: String = "text/plain", _ content: String = "") {
            self.path = path
            self.type = type
            self.content = Array(content.utf8)
        }

        /// The file whose path names its version, before `name`.
        init(versioned name: String, _ type: String, _ content: String) {
            let digest = SHA256.digest(of: Array(content.utf8).span).hexadecimal
            self.init("/v/\(digest.prefix(16))\(name)", type, content)
        }
    }

    let files: [File]

    /// What the list says of every file.
    var listed: [SiteFile] { files.map(\.listed) }

    /// The bytes of the list.
    var listBytes: [UInt8] {
        files.flatMap { file in
            var digest = [UInt8](repeating: 0, count: Digest.byteCount)
            var span = digest.mutableSpan
            file.listed.digest.store(into: &span, at: 0)
            return Self.field(file.path.utf8.count, 2) + Self.field(file.type.utf8.count, 1)
                + Self.field(file.content.count, 8) + digest + file.path.utf8 + file.type.utf8
        }
    }

    /// The whole request that publishes the files.
    var request: [UInt8] { head() + listBytes + files.flatMap(\.content) }

    init(_ files: [File]) {
        self.files = files
    }

    /// `value` in `count` bytes, the least significant first.
    static func field(_ value: Int, _ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    /// The head that publishes the files, with a value of its own in place of any.
    func head(action: Int = 1, fileCount: Int? = nil, listByteCount: Int? = nil, target: Int = -1) -> [UInt8] {
        Array("SITEPUB1".utf8) + Self.field(action, 1) + Self.field(fileCount ?? files.count, 2)
            + Self.field(listByteCount ?? listBytes.count, 4) + Self.field(-1, 8) + Self.field(target, 8)
    }

    /// The checked list of the files.
    func list() throws(PublishedListError) -> PublishedList {
        try PublishedList(listed, digest: SHA256.digest(of: listBytes.span))
    }
}
