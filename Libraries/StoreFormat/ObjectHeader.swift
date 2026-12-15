/// The first bytes of every object: how large it is, how many links it has and what its payload
/// holds. The links follow it, then the payload.
///
/// Part of the store's format on the disk: never move a field.
public struct ObjectHeader: Equatable, Sendable {
    /// The bytes of the header.
    public static let byteCount = 64

    /// The most links an object has.
    public static let maximumLinkCount = 512

    /// What an object starts with: `SWOSOBJ1`, its first character in the lowest byte.
    private static let magic: UInt64 = 0x314a_424f_534f_5753

    /// Where the object's size in bytes lies, 32 bits. The magic lies before it.
    private static let objectByteCountOffset = 8

    /// Where the number of links lies, 32 bits.
    private static let linkCountOffset = 12

    /// Where the schema's name lies.
    private static let schemaNameOffset = 16

    /// Where the schema's version lies, 32 bits.
    private static let schemaVersionOffset = 48

    /// Where the bytes kept for later lie, zero, up to the header's end.
    private static let reservedOffset = 52

    /// What the payload holds.
    public let schema: Schema

    /// How many links the object has.
    public let linkCount: Int

    /// The object's size in bytes: the header, the links and the payload, without the rest of its
    /// last block.
    public let objectByteCount: Int

    /// How many blocks the object takes in a store, with the places of its links and its seal after it:
    /// what a buffer to store it from must hold.
    public var blockCount: Int { Self.blockCount(objectByteCount: objectByteCount, linkCount: linkCount) }

    /// Where the payload starts in the object.
    var payloadOffset: Int { Self.byteCount + linkCount * Digest.byteCount }

    /// The header of an object of `schema` with `linkCount` links and `payloadByteCount` bytes after
    /// them.
    ///
    /// - Throws: ``ObjectError/tooManyLinks`` or ``ObjectError/tooLarge``.
    init(schema: Schema, linkCount: Int, payloadByteCount: Int) throws(ObjectError) {
        guard linkCount <= Self.maximumLinkCount else {
            throw .tooManyLinks
        }

        self.schema = schema
        self.linkCount = linkCount
        objectByteCount = Self.byteCount + linkCount * Digest.byteCount + payloadByteCount

        guard blockCount <= StoreGeometry.maximumObjectBlockCount else {
            throw .tooLarge
        }
    }

    /// The header of the object that starts at `offset` in `bytes`, which may go on past it.
    ///
    /// - Throws: ``ObjectError/damaged`` when no object starts there, or its header says what no
    ///   object's does. The object may still reach past the end of `bytes`.
    public init(in bytes: Span<UInt8>, at offset: Int = 0) throws(ObjectError) {
        guard offset >= 0, bytes.count - offset >= Self.byteCount,
            bytes.littleEndian(at: offset, as: UInt64.self) == Self.magic,
            bytes.extracting(offset + Self.reservedOffset..<offset + Self.byteCount).isZero,
            let name = StoreName(in: bytes, at: offset + Self.schemaNameOffset)
        else {
            throw .damaged
        }

        schema = Schema(name: name, version: bytes.littleEndian(at: offset + Self.schemaVersionOffset))
        linkCount = Int(bytes.littleEndian(at: offset + Self.linkCountOffset, as: UInt32.self))
        objectByteCount = Int(bytes.littleEndian(at: offset + Self.objectByteCountOffset, as: UInt32.self))

        guard linkCount <= Self.maximumLinkCount, blockCount <= StoreGeometry.maximumObjectBlockCount,
            objectByteCount >= Self.byteCount + linkCount * Digest.byteCount
        else {
            throw .damaged
        }
    }

    /// How many blocks an object of `objectByteCount` bytes and `linkCount` links takes in a store.
    private static func blockCount(objectByteCount: Int, linkCount: Int) -> Int {
        StoreGeometry.blockCount(
            for: objectByteCount + linkCount * LocationPair.byteCount + ObjectSeal.byteCount)
    }

    /// Stores the header at the start of `bytes`.
    ///
    /// - Precondition: `bytes` holds ``byteCount`` bytes.
    func store(into bytes: inout MutableSpan<UInt8>) {
        bytes.storeLittleEndian(Self.magic, at: 0)
        bytes.storeLittleEndian(UInt32(objectByteCount), at: Self.objectByteCountOffset)
        bytes.storeLittleEndian(UInt32(linkCount), at: Self.linkCountOffset)
        schema.name.store(into: &bytes, at: Self.schemaNameOffset)
        bytes.storeLittleEndian(schema.version, at: Self.schemaVersionOffset)
        bytes.clear(Self.reservedOffset..<Self.byteCount)
    }

    /// The object's link `index`, read from `bytes`, the object's bytes.
    ///
    /// - Precondition: `index` is below ``linkCount``, and `bytes` holds the object's links.
    public func link(_ index: Int, in bytes: Span<UInt8>) -> Digest {
        precondition(index >= 0 && index < linkCount, "an object has no such link")
        return Digest(in: bytes, at: Self.byteCount + index * Digest.byteCount)
    }
}
