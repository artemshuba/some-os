/// What one object holds, apart from any buffer: a schema, links and a payload.
public struct ObjectContents: Equatable, Sendable {
    /// What the payload holds, and the object's size.
    public let header: ObjectHeader

    /// The digests of the objects it links to.
    public let links: [Digest]

    /// The payload's bytes.
    let payload: [UInt8]

    /// The object's digest.
    var digest: Digest {
        var bytes = [UInt8](repeating: 0, count: header.objectByteCount)
        var span = bytes.mutableSpan
        store(into: &span)
        return SHA256.digest(of: bytes.span)
    }

    /// The object that holds `value`.
    ///
    /// - Throws: ``ObjectError/tooLarge`` or ``ObjectError/tooManyLinks``.
    public init<Value: StoredValue>(encoding value: Value) throws(ObjectError) {
        var encoder = ObjectEncoder()
        value.encode(into: &encoder)
        header = try ObjectHeader(
            schema: Value.schema, linkCount: encoder.links.count, payloadByteCount: encoder.payload.count)
        links = encoder.links
        payload = encoder.payload
    }

    /// The object of `schema` that links to `links` and holds `payload`.
    ///
    /// - Throws: ``ObjectError/tooLarge`` or ``ObjectError/tooManyLinks``.
    init(schema: Schema, links: [Digest], payload: [UInt8]) throws(ObjectError) {
        header = try ObjectHeader(schema: schema, linkCount: links.count, payloadByteCount: payload.count)
        self.links = links
        self.payload = payload
    }

    /// The object at the start of `bytes`, which may go on past it.
    ///
    /// - Throws: ``ObjectError/damaged`` when the bytes are no object, or end inside it.
    public init(in bytes: Span<UInt8>) throws(ObjectError) {
        header = try ObjectHeader(in: bytes)

        guard header.objectByteCount <= bytes.count else {
            throw .damaged
        }

        var links: [Digest] = []
        var payload: [UInt8] = []
        links.reserveCapacity(header.linkCount)
        payload.reserveCapacity(header.objectByteCount - header.payloadOffset)

        for index in 0..<header.linkCount {
            links.append(header.link(index, in: bytes))
        }

        for index in header.payloadOffset..<header.objectByteCount {
            payload.append(bytes[index])
        }

        self.links = links
        self.payload = payload
    }

    /// The value the object holds.
    ///
    /// - Throws: ``ObjectError/wrongSchema`` when it holds another type's,
    ///   ``ObjectError/unsupportedVersion`` when the type does not read its version, and
    ///   ``ObjectError/damaged`` when the payload is no value of the type, or more than one.
    public func decoded<Value: StoredValue>(as type: Value.Type = Value.self) throws(ObjectError) -> Value {
        guard header.schema.name == Value.schema.name else {
            throw .wrongSchema
        }

        var decoder = ObjectDecoder(payload: payload, links: links)
        let value = try Value(from: &decoder, version: header.schema.version)
        try decoder.finish()
        return value
    }

    /// Stores the object at the start of `bytes`, and clears the rest of them.
    ///
    /// - Precondition: `bytes` holds the object.
    public func store(into bytes: inout MutableSpan<UInt8>) {
        precondition(bytes.count >= header.objectByteCount, "an object does not fit the bytes given for it")
        header.store(into: &bytes)

        for index in links.indices {
            links[index].store(into: &bytes, at: ObjectHeader.byteCount + index * Digest.byteCount)
        }

        for index in payload.indices {
            bytes[header.payloadOffset + index] = payload[index]
        }

        bytes.clear(header.objectByteCount..<bytes.count)
    }
}
