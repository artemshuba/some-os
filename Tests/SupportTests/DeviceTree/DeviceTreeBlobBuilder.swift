import Support

/// Builds small device tree blobs, well-formed or deliberately broken, for ``DeviceTreeTests`` and
/// ``DeviceTreeRefusalTests``.
///
/// It emits the structure block token by token, collects property names into a strings block, and
/// lays the blob out the way `dtc` does: the header, an empty memory reservation block, the
/// structure block, then the strings block (Devicetree Specification, release v0.4, chapter 5). It
/// checks nothing, so a test can write tokens in any order, and damage the header of the result.
struct DeviceTreeBlobBuilder {
    /// A built blob: the bytes the reader reads, which a test may change first.
    struct Blob: ByteSource {
        /// The blob's bytes, header first.
        var bytes: [UInt8]

        /// How many bytes the blob has, the header included.
        var byteCount: Int {
            bytes.count
        }

        /// The byte at `offset`. Traps outside the blob, as the protocol says, so a reader that
        /// reads past its checks crashes the test.
        func byte(at offset: Int) -> UInt8 {
            bytes[offset]
        }

        /// The header field `field`.
        func header(_ field: HeaderField) -> UInt32 {
            let fieldBytes = bytes[field.rawValue..<field.rawValue + DeviceTreeBlobBuilder.wordByteCount]
            return fieldBytes.reduce(0) { value, byte in value << UInt8.bitWidth | UInt32(byte) }
        }

        /// Replaces the header field `field` with `value`, big-endian.
        mutating func setHeader(_ field: HeaderField, to value: UInt32) {
            let fieldRange = field.rawValue..<field.rawValue + DeviceTreeBlobBuilder.wordByteCount
            bytes.replaceSubrange(fieldRange, with: DeviceTreeBlobBuilder.bigEndian(value))
        }
    }

    /// The fields of the header, by their offset in bytes (DTSpec v0.4, section 5.2).
    enum HeaderField: Int {
        case magic = 0
        case totalSize = 4
        case structureOffset = 8
        case stringsOffset = 12
        case memoryReservationOffset = 16
        case version = 20
        case lastCompatibleVersion = 24
        case bootCPU = 28
        case stringsByteCount = 32
        case structureByteCount = 36
    }

    /// The tokens of the structure block (DTSpec v0.4, section 5.4.1).
    enum Token: UInt32 {
        case beginNode = 1
        case endNode = 2
        case property = 3
        case noOperation = 4
        case end = 9
    }

    /// The header's `magic` (DTSpec v0.4, section 5.2).
    static let magic: UInt32 = 0xd00d_feed

    /// The size of a token, a cell and a header field in bytes (DTSpec v0.4, sections 5.2 and 5.4.1).
    static let wordByteCount = 4

    /// The size of the header in bytes (DTSpec v0.4, section 5.2).
    static let headerByteCount = 40

    /// The version every built blob says it has: what QEMU and `dtc` write (DTSpec v0.4, section
    /// 5.2).
    static let version: UInt32 = 17

    /// The oldest version every built blob says it is compatible with: 16, as the specification
    /// requires of a version 17 blob (DTSpec v0.4, section 5.2, `last_comp_version`).
    static let lastCompatibleVersion: UInt32 = 16

    /// The size of the memory reservation block: one entry of two zero 64-bit numbers, which ends the
    /// list (DTSpec v0.4, section 5.3.2).
    static let memoryReservationByteCount = 16

    /// Where the structure block starts in every built blob, in bytes.
    static let structureOffset = headerByteCount + memoryReservationByteCount

    /// The structure block written so far.
    private var structure: [UInt8] = []

    /// The strings block written so far.
    private var strings: [UInt8] = []

    /// Where the next token goes, in bytes from the start of the blob: the offset the reader reports
    /// for a malformed token written next.
    var nextTokenOffset: Int {
        Self.structureOffset + structure.count
    }

    /// A blob of one root node: `body` writes its contents, and `FDT_END` follows.
    static func tree(_ body: (inout Self) -> Void = { _ in }) -> Blob {
        var builder = Self()
        builder.node("", body)
        builder.token(.end)

        return builder.build()
    }

    /// A blob of `depth` nested nodes, the root counted, each with one child but the last.
    static func nested(depth: Int) -> Blob {
        var builder = Self()
        builder.beginNode("")
        for _ in 1..<depth {
            builder.beginNode("n")
        }

        for _ in 0..<depth {
            builder.token(.endNode)
        }

        builder.token(.end)

        return builder.build()
    }

    /// The four bytes of `value`, most significant first.
    static func bigEndian(_ value: UInt32) -> [UInt8] {
        (0..<wordByteCount).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * UInt8.bitWidth)) }
    }

    /// Writes `FDT_BEGIN_NODE` and the name, then `body`, then `FDT_END_NODE`.
    mutating func node(_ name: String, _ body: (inout Self) -> Void = { _ in }) {
        beginNode(name)
        body(&self)
        token(.endNode)
    }

    /// Writes `FDT_BEGIN_NODE` and the name, NUL-terminated and padded, and leaves the node open.
    mutating func beginNode(_ name: String) {
        token(.beginNode)
        structure += Array(name.utf8) + [0]
        pad()
    }

    /// Writes a property whose value is big-endian cells.
    mutating func property(_ name: String, cells: UInt32...) {
        property(name, value: cells.flatMap(Self.bigEndian))
    }

    /// Writes a property whose value is a list of NUL-terminated strings.
    mutating func property(_ name: String, strings values: String...) {
        property(name, value: values.flatMap { Array($0.utf8) + [0] })
    }

    /// Writes a property with the bytes `value`, its name added to the strings block.
    mutating func property(_ name: String, value: [UInt8]) {
        let nameOffset = UInt32(strings.count)
        strings += Array(name.utf8) + [0]
        property(nameOffset: nameOffset, value: value)
    }

    /// Writes a property whose name is at `nameOffset` in the strings block, whatever is there.
    mutating func property(nameOffset: UInt32, value: [UInt8]) {
        token(.property)
        word(UInt32(value.count))
        word(nameOffset)
        structure += value
        pad()
    }

    /// Appends `name` to the strings block without a NUL, and returns where it starts there.
    mutating func unterminatedName(_ name: String) -> UInt32 {
        let nameOffset = UInt32(strings.count)
        strings += Array(name.utf8)

        return nameOffset
    }

    /// Writes `bytes` into the structure block as they are, with no NUL and no padding.
    mutating func bytes(_ bytes: [UInt8]) {
        structure += bytes
    }

    /// Writes one token with no data.
    mutating func token(_ token: Token) {
        word(token.rawValue)
    }

    /// Writes one big-endian 32-bit word: a token the format does not have, or a broken field.
    mutating func word(_ value: UInt32) {
        structure += Self.bigEndian(value)
    }

    /// The blob: a version 17 header, compatible back to 16, then the blocks.
    func build() -> Blob {
        let stringsOffset = Self.structureOffset + structure.count
        let totalSize = stringsOffset + strings.count

        var blob = Blob(bytes: [UInt8](repeating: 0, count: Self.structureOffset) + structure + strings)
        blob.setHeader(.magic, to: Self.magic)
        blob.setHeader(.totalSize, to: UInt32(totalSize))
        blob.setHeader(.structureOffset, to: UInt32(Self.structureOffset))
        blob.setHeader(.stringsOffset, to: UInt32(stringsOffset))
        blob.setHeader(.memoryReservationOffset, to: UInt32(Self.headerByteCount))
        blob.setHeader(.version, to: Self.version)
        blob.setHeader(.lastCompatibleVersion, to: Self.lastCompatibleVersion)
        blob.setHeader(.stringsByteCount, to: UInt32(strings.count))
        blob.setHeader(.structureByteCount, to: UInt32(structure.count))

        return blob
    }

    /// Writes zeros up to the next 4-byte boundary (DTSpec v0.4, section 5.4.1).
    private mutating func pad() {
        while structure.count % Self.wordByteCount != 0 {
            structure.append(0)
        }
    }
}
