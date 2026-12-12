/// A flattened device tree: the description of a machine that a loader hands to a kernel.
///
/// The blob is a header, a structure block of 32-bit tokens that spells out the tree of nodes and
/// their properties, and a strings block that holds the properties' names; every number in it is
/// big-endian (Devicetree Specification, release v0.4, chapter 5). The reader implements version 17
/// of the format.
///
/// Making one checks the input once: the header, that the blocks lie inside it, and every token
/// of the structure block. After that every question below has an answer and none traps. The reader
/// keeps no table and allocates nothing: a ``Node`` is the offset of its first token and its
/// parent's two cell counts, and each question walks the checked tokens again. A tree of a few dozen
/// nodes, like QEMU's, makes that fast enough.
///
/// The bytes come from a ``ByteSource``, one at a time, so the same reader runs over the memory the
/// loader filled, where the MMU is off and a wider unaligned load would fault, and over an array in a
/// host test.
///
/// - Context: Any. Allocates nothing and takes no lock; the source is only read.
public struct DeviceTree<Source: ByteSource> {
    /// The tokens of the structure block (DTSpec v0.4, section 5.4.1).
    enum Token: UInt32 {
        /// `FDT_BEGIN_NODE`: a node starts; its NUL-terminated name follows, padded to 4 bytes.
        case beginNode = 0x1

        /// `FDT_END_NODE`: the innermost open node ends.
        case endNode = 0x2

        /// `FDT_PROP`: a property of the open node; its value's length, the offset of its name in
        /// the strings block, and the value, padded to 4 bytes, follow.
        case property = 0x3

        /// `FDT_NOP`: ignored by the reader.
        case noOperation = 0x4

        /// `FDT_END`: the structure block ends.
        case end = 0x9
    }

    /// The blob's size and the places of its two blocks, read from a header that passed its checks.
    private struct Header {
        var byteCount: Int
        var structure: Range<Int>
        var strings: Range<Int>
    }

    // MARK: - Format

    /// The size of a token, a cell and every header field, in bytes: 32 bits (DTSpec v0.4, sections
    /// 5.2 and 5.4.1).
    ///
    /// A generic type cannot hold a stored constant, so this and the constants below are computed.
    static var wordByteCount: Int { 4 }

    /// The size of the header in bytes: ten 32-bit fields (DTSpec v0.4, section 5.2).
    private static var headerByteCount: Int { 40 }

    /// The value of the header's `magic` field (DTSpec v0.4, section 5.2).
    private static var magic: UInt32 { 0xd00d_feed }

    /// The format version the reader implements. A blob is read when its `last_comp_version` is at
    /// most this (DTSpec v0.4, section 5.1).
    private static var implementedVersion: UInt32 { 17 }

    /// Where `magic` is in the header, in bytes from its start (DTSpec v0.4, section 5.2).
    private static var magicOffset: Int { 0 }

    /// Where `totalsize`, the size of the whole blob in bytes, is in the header (DTSpec v0.4,
    /// section 5.2).
    private static var totalSizeOffset: Int { 4 }

    /// Where `off_dt_struct`, the offset of the structure block, is in the header (DTSpec v0.4,
    /// section 5.2).
    private static var structureOffsetOffset: Int { 8 }

    /// Where `off_dt_strings`, the offset of the strings block, is in the header (DTSpec v0.4,
    /// section 5.2).
    private static var stringsOffsetOffset: Int { 12 }

    /// The format version (DTSpec v0.4, section 5.2). Version 17 supplies `size_dt_struct`.
    private static var versionOffset: Int { 20 }

    /// Where `last_comp_version` is in the header (DTSpec v0.4, section 5.2).
    private static var lastCompatibleVersionOffset: Int { 24 }

    /// Where `size_dt_strings`, the size of the strings block in bytes, is in the header (DTSpec
    /// v0.4, section 5.2).
    private static var stringsByteCountOffset: Int { 32 }

    /// Where `size_dt_struct`, the size of the structure block in bytes, is in the header (DTSpec
    /// v0.4, section 5.2).
    private static var structureByteCountOffset: Int { 36 }

    /// How deep nodes may nest, the root counted as the first level.
    ///
    /// QEMU's `virt` tree is six levels deep (`/cpus/cpu-map/socket0/cluster0/core0`), so nesting
    /// far beyond that is taken as a corrupt blob and gets its own error. The limit also bounds
    /// what any later code that recurses into the tree, or keeps state per level, must be ready
    /// for.
    private static var maximumDepth: Int { 16 }

    // MARK: - State

    /// The size of the blob in bytes, from its header.
    public let byteCount: Int

    /// Where the bytes come from. Every offset below is from its start.
    let source: Source

    /// Where the structure block lies, checked to be inside the blob and 4-byte aligned.
    let structure: Range<Int>

    /// Where the strings block lies, checked to be inside the blob.
    let strings: Range<Int>

    /// The root node.
    public var root: Node {
        // The check of the structure block has shown that the first token other than `FDT_NOP`
        // begins the root.
        Node(
            tree: self,
            offset: offsetSkippingNoOperations(from: structure.lowerBound),
            parentAddressCells: Node.rootParentCells,
            parentSizeCells: Node.rootParentCells
        )
    }

    /// The first `reg` entry for the first enabled child of the root
    /// whose `device_type` is "memory" (DTSpec v0.4, section 3.4).
    ///
    /// Nil when there is no such node, when its first entry is missing or does not fit 64 bits, or
    /// when the stretch would end beyond the 64-bit address space; the caller says that memory is
    /// not described.
    public var memory: Range<PhysicalAddress>? {
        var children = root.children
        while let node = children.next() {
            if node.isEnabled && node.isMemory {
                guard let block = node.registerBlock(0) else {
                    return nil
                }

                let (end, overflowed) = block.start.addingReportingOverflow(block.byteCount)
                return overflowed ? nil : PhysicalAddress(block.start)..<PhysicalAddress(end)
            }
        }

        return nil
    }

    // MARK: - Making a tree

    /// Checks `source` and makes its tree. Its bytes must remain unchanged for the life of all views.
    ///
    /// Checks the header length, magic, version and total size in order, then verifies that
    /// the two blocks fit inside the blob without overlapping. Finally it walks every structure
    /// token once. The first failed check throws before the caller can read the tree.
    public init(_ source: Source) throws(DeviceTreeError) {
        let header = try Self.checkedHeader(of: source)

        self.source = source
        self.byteCount = header.byteCount
        self.structure = header.structure
        self.strings = header.strings

        try checkStructure()
    }

    // MARK: - Reading bytes

    /// `offset` rounded up to the next 4-byte boundary, where the next token starts (DTSpec v0.4,
    /// section 5.4.1).
    static func aligned(_ offset: Int) -> Int {
        (offset + wordByteCount - 1) / wordByteCount * wordByteCount
    }

    /// The big-endian 32-bit number at `offset` in the blob.
    func word(at offset: Int) -> UInt32 {
        Self.word(in: source, at: offset)
    }

    /// The offset one past the NUL that ends the string starting at `offset`, or nil when no NUL
    /// comes before `limit`.
    func offsetAfterString(at offset: Int, limit: Int) -> Int? {
        var cursor = offset
        while cursor < limit {
            if source.byte(at: cursor) == 0 {
                return cursor + 1
            }

            cursor += 1
        }

        return nil
    }

    /// The offset of the first token at or after `offset` that is not `FDT_NOP`.
    ///
    /// - Important: Only for offsets inside a structure block that passed its check.
    func offsetSkippingNoOperations(from offset: Int) -> Int {
        var cursor = offset
        while word(at: cursor) == Token.noOperation.rawValue {
            cursor += Self.wordByteCount
        }

        return cursor
    }

    /// The offset of the token after the one at `offset`, past its name or value and padding.
    ///
    /// - Important: Only for the offset of a token inside a structure block that passed its check.
    func offsetAfterToken(at offset: Int) -> Int {
        switch Token(rawValue: word(at: offset)) {
        case .beginNode:
            // The check found the name's NUL inside the structure block.
            let nameEnd = offsetAfterString(at: offset + Self.wordByteCount, limit: structure.upperBound)
            return Self.aligned(nameEnd ?? structure.upperBound)
        case .property:
            let valueByteCount = Int(word(at: offset + Property.lengthOffset))
            return Self.aligned(offset + Property.valueOffset + valueByteCount)
        default:
            return offset + Self.wordByteCount
        }
    }

    /// The offset of the token after the `FDT_END_NODE` that closes the node beginning at `offset`.
    ///
    /// - Important: Only for the offset of an `FDT_BEGIN_NODE` inside a structure block that passed
    ///   its check, where every node is closed.
    func offsetAfterNode(beginningAt offset: Int) -> Int {
        var cursor = offset
        var depth = 0
        repeat {
            switch Token(rawValue: word(at: cursor)) {
            case .beginNode:
                depth += 1
            case .endNode:
                depth -= 1
            default:
                break
            }

            cursor = offsetAfterToken(at: cursor)
        } while depth > 0

        return cursor
    }

    // MARK: - Checking the blob

    /// Reads and checks the header: steps 1 to 5 of ``init(_:)``.
    private static func checkedHeader(of source: Source) throws(DeviceTreeError) -> Header {
        guard source.byteCount >= headerByteCount else {
            throw .truncatedHeader(byteCount: source.byteCount)
        }

        let magic = word(in: source, at: magicOffset)
        guard magic == Self.magic else {
            throw .wrongMagic(found: magic)
        }

        let lastCompatibleVersion = word(in: source, at: lastCompatibleVersionOffset)
        let version = word(in: source, at: versionOffset)
        guard version >= implementedVersion, lastCompatibleVersion <= implementedVersion else {
            throw .unsupportedVersion(lastCompatibleVersion: lastCompatibleVersion)
        }

        let totalByteCount = Int(word(in: source, at: totalSizeOffset))
        guard totalByteCount <= source.byteCount else {
            throw .sizeBeyondSource(totalByteCount: totalByteCount, availableByteCount: source.byteCount)
        }

        // Each field is 32 bits, so the sums below stay far from the limit of a 64-bit `Int`.
        let structureStart = Int(word(in: source, at: structureOffsetOffset))
        let structureEnd = structureStart + Int(word(in: source, at: structureByteCountOffset))
        let stringsStart = Int(word(in: source, at: stringsOffsetOffset))
        let stringsEnd = stringsStart + Int(word(in: source, at: stringsByteCountOffset))
        guard
            structureStart >= headerByteCount, structureEnd <= totalByteCount,
            structureStart % wordByteCount == 0, structureEnd % wordByteCount == 0,
            stringsStart >= headerByteCount, stringsEnd <= totalByteCount
        else {
            throw .blockOutsideBlob
        }

        if stringsStart < stringsEnd && structureStart < structureEnd
            && stringsStart < structureEnd && structureStart < stringsEnd
        {
            throw .overlappingBlocks
        }

        return Header(
            byteCount: totalByteCount,
            structure: structureStart..<structureEnd,
            strings: stringsStart..<stringsEnd
        )
    }

    /// The big-endian 32-bit number at `offset` in `source`, assembled from four one-byte loads.
    private static func word(in source: Source, at offset: Int) -> UInt32 {
        var value: UInt32 = 0
        for byteIndex in 0..<wordByteCount {
            value = value << UInt8.bitWidth | UInt32(source.byte(at: offset + byteIndex))
        }

        return value
    }

    /// Walks every token of the structure block once: step 6 of ``init(_:)``.
    ///
    /// Each token must be one of the five; names, values and property names must end inside their
    /// blocks; nodes must nest and close; a node's properties must come before its children; there
    /// must be exactly one root, and `FDT_END` must follow it (DTSpec v0.4, sections 5.4.1 and
    /// 5.4.2). A property after a child would otherwise be invisible to ``Node/property(_:)``, and
    /// a late `status = "disabled"` would read as enabled.
    private func checkStructure() throws(DeviceTreeError) {
        var cursor = structure.lowerBound
        var depth = 0
        var hasRoot = false

        // Whether a child of the open node has closed, after which the node may have no more
        // properties: cleared when a node opens, set when one closes.
        var followsChild = false

        while true {
            guard cursor <= structure.upperBound - Self.wordByteCount, let token = Token(rawValue: word(at: cursor))
            else {
                throw .malformedStructure(byteOffset: cursor)
            }

            switch token {
            case .beginNode:
                guard depth > 0 || !hasRoot else {
                    throw .malformedStructure(byteOffset: cursor)
                }
                guard depth < Self.maximumDepth else {
                    throw .nestingTooDeep
                }

                cursor = try offsetAfterCheckedNodeName(at: cursor)
                depth += 1
                hasRoot = true
                followsChild = false
            case .endNode:
                guard depth > 0 else {
                    throw .malformedStructure(byteOffset: cursor)
                }

                cursor += Self.wordByteCount
                depth -= 1
                followsChild = true
            case .property:
                guard depth > 0, !followsChild else {
                    throw .malformedStructure(byteOffset: cursor)
                }

                cursor = try offsetAfterCheckedProperty(at: cursor)
            case .noOperation:
                cursor += Self.wordByteCount
            case .end:
                guard depth == 0, hasRoot, cursor + Self.wordByteCount == structure.upperBound else {
                    throw .malformedStructure(byteOffset: cursor)
                }

                return
            }
        }
    }

    /// The offset of the token after the `FDT_BEGIN_NODE` at `offset`, once its name is shown to end
    /// inside the structure block.
    private func offsetAfterCheckedNodeName(at offset: Int) throws(DeviceTreeError) -> Int {
        guard let nameEnd = offsetAfterString(at: offset + Self.wordByteCount, limit: structure.upperBound) else {
            throw .malformedStructure(byteOffset: offset)
        }

        return Self.aligned(nameEnd)
    }

    /// The offset of the token after the `FDT_PROP` at `offset`, once its value is shown to lie inside
    /// the structure block and its name to start, and end, inside the strings block.
    private func offsetAfterCheckedProperty(at offset: Int) throws(DeviceTreeError) -> Int {
        let valueStart = offset + Property.valueOffset
        guard valueStart <= structure.upperBound else {
            throw .malformedStructure(byteOffset: offset)
        }

        let valueByteCount = Int(word(at: offset + Property.lengthOffset))
        let nameStart = strings.lowerBound + Int(word(at: offset + Property.nameOffsetOffset))
        guard
            valueByteCount <= structure.upperBound - valueStart, nameStart < strings.upperBound,
            offsetAfterString(at: nameStart, limit: strings.upperBound) != nil
        else {
            throw .malformedStructure(byteOffset: offset)
        }

        return Self.aligned(valueStart + valueByteCount)
    }
}
