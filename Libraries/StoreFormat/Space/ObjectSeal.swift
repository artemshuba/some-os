/// What the store adds after an object on the disk: where each of its links lies, zeros to the end of
/// its last block, then where the object itself lies and a checksum of everything before.
///
/// The digest covers the object alone, so equal values have one name wherever they lie. The seal covers
/// the addresses, and that these blocks are the ones they should be.
///
/// Part of the store's format on the disk: never change a number or an order of it.
enum ObjectSeal {
    /// The bytes of the object's own places and the checksum, at the end of its last block.
    static let byteCount = 48

    /// How many blocks an object of `header` takes with its links' places and its seal.
    static func blockCount(for header: ObjectHeader) -> Int {
        StoreGeometry.blockCount(
            for: header.objectByteCount + header.linkCount * LocationPair.byteCount + byteCount)
    }

    /// Writes the places of the links, `links`, and of the object itself, `places`, after the object of
    /// `header` at the start of `bytes`, its whole blocks, and clears what lies between.
    static func store(
        _ places: LocationPair,
        links: borrowing [LocationPair],
        after header: ObjectHeader,
        into bytes: inout MutableSpan<UInt8>
    ) {
        precondition(links.count == header.linkCount, "an object is sealed without a place for each link")
        bytes.clear(header.objectByteCount..<bytes.count)

        for index in links.indices {
            links[index].store(into: &bytes, at: header.objectByteCount + index * LocationPair.byteCount)
        }

        let placesOffset = bytes.count - byteCount
        let checksumOffset = bytes.count - Digest.byteCount
        places.store(into: &bytes, at: placesOffset)
        SHA256.digest(of: bytes.span.extracting(0..<checksumOffset)).store(into: &bytes, at: checksumOffset)
    }

    /// The header of the object that `bytes`, whole blocks, hold, once its name, its places and its seal
    /// were found to be the ones `link` says; nil when anything differs.
    static func header(of link: StoredLink, in bytes: Span<UInt8>) -> ObjectHeader? {
        let checksumOffset = bytes.count - Digest.byteCount
        let placesOffset = bytes.count - byteCount

        guard let header = try? ObjectHeader(in: bytes), blockCount(for: header) == link.places.primary.blockCount,
            bytes.count == link.places.primary.blockCount * StoreGeometry.blockByteCount,
            LocationPair(in: bytes, at: placesOffset) == link.places,
            link.places.primary.hasLinks == (header.linkCount > 0)
        else {
            return nil
        }

        let linksEnd = header.objectByteCount + header.linkCount * LocationPair.byteCount

        guard bytes.extracting(linksEnd..<placesOffset).isZero,
            SHA256.digest(of: bytes.extracting(0..<checksumOffset)) == Digest(in: bytes, at: checksumOffset),
            SHA256.digest(of: bytes.extracting(0..<header.objectByteCount)) == link.digest
        else {
            return nil
        }

        return header
    }

    /// The links of the object of `header` in `bytes`, each with its places.
    ///
    /// - Throws: ``ObjectError/damaged`` when a link has none.
    static func links(of header: ObjectHeader, in bytes: Span<UInt8>) throws(ObjectError) -> [StoredLink] {
        var links: [StoredLink] = []
        links.reserveCapacity(header.linkCount)

        for index in 0..<header.linkCount {
            let offset = header.objectByteCount + index * LocationPair.byteCount

            guard let places = LocationPair(in: bytes, at: offset) else {
                throw .damaged
            }

            links.append(StoredLink(digest: header.link(index, in: bytes), places: places))
        }

        return links
    }
}
