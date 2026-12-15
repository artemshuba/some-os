/// One of the store's own objects: a root, or a node of a tree. One block, kept twice.
struct StoreObject: Equatable, Sendable {
    /// What the payload holds.
    let schema: Schema

    /// The objects it links to.
    let links: [StoredLink]

    /// The payload's bytes.
    let payload: [UInt8]

    /// The object of `schema` that `encoder` was given.
    init(schema: Schema, _ encoder: consuming LinkedEncoder) {
        self.schema = schema
        payload = encoder.payload

        var links: [StoredLink] = []

        for (digest, places) in zip(encoder.links, encoder.places) {
            links.append(StoredLink(digest: digest, places: places))
        }

        self.links = links
    }

    /// The object of `header` in `bytes`, a block's, that ``ObjectSeal`` found whole.
    ///
    /// - Throws: ``ObjectError/damaged`` when a link has no place.
    init(_ header: ObjectHeader, in bytes: Span<UInt8>) throws(ObjectError) {
        var payload: [UInt8] = []
        payload.reserveCapacity(header.objectByteCount - header.payloadOffset)

        for index in header.payloadOffset..<header.objectByteCount {
            payload.append(bytes[index])
        }

        schema = header.schema
        links = try ObjectSeal.links(of: header, in: bytes)
        self.payload = payload
    }

    /// The object's bytes without its seal.
    ///
    /// - Throws: ``ObjectError/tooLarge`` or ``ObjectError/tooManyLinks``.
    func contents() throws(ObjectError) -> ObjectContents {
        try ObjectContents(schema: schema, links: links.map { $0.digest }, payload: payload)
    }

    /// A decoder of the object, which must be of the schema `name`.
    ///
    /// - Throws: ``ObjectError/wrongSchema`` and ``ObjectError/unsupportedVersion``.
    func decoder(of schema: Schema) throws(ObjectError) -> LinkedDecoder {
        guard self.schema.name == schema.name else {
            throw .wrongSchema
        }

        guard self.schema.version == schema.version else {
            throw .unsupportedVersion
        }

        return LinkedDecoder(payload: payload, links: links)
    }
}
