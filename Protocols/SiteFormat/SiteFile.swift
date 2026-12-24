import StoreFormat

/// One file of a published site: where a request finds it, what it is and which bytes it has.
public struct SiteFile: Equatable, Sendable {
    /// What the path of a versioned file starts with.
    private static let versionPrefix = "/v/"

    /// How many hexadecimal digits of the digest follow ``versionPrefix``.
    private static let versionDigitCount = 16

    /// What the name of a content's entry starts with, which keeps it apart from the manifest's.
    private static let contentPrefix = "f."

    /// How many hexadecimal digits of the digest the name of a content's entry holds, 112 bits: as many as
    /// fit, in whole bytes. The manifest holds all of them.
    private static let contentDigitCount = 28

    /// The bytes one file takes in a manifest beside its path and its type: their two lengths, its own, its
    /// digest with a length, and whether it is carried.
    private static let fixedByteCount = 53

    /// The path a request names it by, which starts with `/`.
    public let path: [UInt8]

    /// Its media type, for `Content-Type`.
    public let type: [UInt8]

    /// How many bytes it has.
    public let byteCount: UInt64

    /// The SHA-256 of its bytes.
    public let digest: Digest

    /// Whether it belongs to the publication before, whose pages may still ask for it.
    public let isCarried: Bool

    /// The entry that holds its bytes. Files with equal bytes share it, in one revision and from one to the
    /// next.
    public var contentName: StoreName {
        StoreName(stringLiteral: Self.contentPrefix + Self.text(of: digest, digitCount: Self.contentDigitCount))
    }

    /// Whether its path is one of those that name a version: `/v/`, the start of a digest and a name. What is
    /// there never changes, so a client may keep it for good.
    public var isVersioned: Bool { path.starts(with: Self.versionPrefix.utf8) }

    /// How many bytes it takes in the encoding of a manifest.
    var encodedByteCount: Int { Self.fixedByteCount + path.count + type.count }

    /// Whether its path names no version, or the version its digest says, with a name after it.
    var hasTrueVersion: Bool {
        guard isVersioned else {
            return true
        }

        let start = Self.versionPrefix + Self.text(of: digest, digitCount: Self.versionDigitCount) + "/"
        return path.starts(with: start.utf8) && path.count > start.utf8.count
    }

    /// The file at `path` of the type `type`, whose `byteCount` bytes have the SHA-256 `digest`.
    public init(path: [UInt8], type: [UInt8], byteCount: UInt64, digest: Digest, isCarried: Bool = false) {
        self.path = path
        self.type = type
        self.byteCount = byteCount
        self.digest = digest
        self.isCarried = isCarried
    }

    /// The first `digitCount` hexadecimal digits of `digest`.
    private static func text(of digest: Digest, digitCount: Int) -> String {
        String(decoding: digest.hexadecimal.utf8.prefix(digitCount), as: UTF8.self)
    }

    /// The same file, as one of the publication before.
    func carried() -> SiteFile {
        SiteFile(path: path, type: type, byteCount: byteCount, digest: digest, isCarried: true)
    }
}
