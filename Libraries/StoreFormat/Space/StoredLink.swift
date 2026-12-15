/// A link of the store's own: the object's name, and where it lies.
///
/// The digest says whether what was read is the object; the places save the store an index of all
/// objects.
struct StoredLink: BitwiseCopyable, Equatable, Sendable {
    /// The object's digest.
    let digest: Digest

    /// Where it lies.
    let places: LocationPair

    /// The object of `digest` at `places`.
    init(digest: Digest, places: LocationPair) {
        self.digest = digest
        self.places = places
    }

    /// The link whose digest lies at `offset` in `bytes` and whose places follow it; nil when both are
    /// zero.
    ///
    /// - Precondition: `bytes` holds the bytes of both from `offset`.
    /// - Throws: ``ObjectError/damaged`` when they are neither a link nor zero.
    static func optional(in bytes: Span<UInt8>, at offset: Int) throws(ObjectError) -> StoredLink? {
        let placesOffset = offset + Digest.byteCount

        if bytes.extracting(offset..<placesOffset + LocationPair.byteCount).isZero {
            return nil
        }

        guard let places = LocationPair(in: bytes, at: placesOffset) else {
            throw .damaged
        }

        return StoredLink(digest: Digest(in: bytes, at: offset), places: places)
    }

    /// Stores the digest at `offset` in `bytes`, and the places after it.
    ///
    /// - Precondition: `bytes` holds the bytes of both from `offset`.
    func store(into bytes: inout MutableSpan<UInt8>, at offset: Int) {
        digest.store(into: &bytes, at: offset)
        places.store(into: &bytes, at: offset + Digest.byteCount)
    }
}
