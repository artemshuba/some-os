/// Where the store's own objects read their encoding from, in the order ``LinkedEncoder`` wrote it.
///
/// Every read can find the bytes wrong, and says so with ``ObjectError/damaged``.
struct LinkedDecoder: ~Copyable {
    /// The payload and the links' digests.
    private var decoder: ObjectDecoder

    /// The links, with their places.
    private let links: [StoredLink]

    /// How many links were read.
    private var linkPosition = 0

    /// A decoder of `payload` and `links`.
    init(payload: [UInt8], links: [StoredLink]) {
        decoder = ObjectDecoder(payload: payload, links: links.map { $0.digest })
        self.links = links
    }

    /// The next integer.
    mutating func readInteger<Value: FixedWidthInteger>(
        as type: Value.Type = Value.self
    ) throws(ObjectError) -> Value {
        try decoder.readInteger()
    }

    /// The next name.
    mutating func readName() throws(ObjectError) -> StoreName {
        try decoder.readName()
    }

    /// The next link.
    mutating func readLink() throws(ObjectError) -> StoredLink {
        _ = try decoder.readLinkDigest()
        linkPosition += 1
        return links[linkPosition - 1]
    }

    /// Checks that everything was read.
    consuming func finish() throws(ObjectError) {
        try decoder.finish()
    }
}
