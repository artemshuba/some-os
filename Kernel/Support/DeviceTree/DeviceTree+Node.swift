extension DeviceTree {
    /// One node: a device, a bus, or a group of settings.
    ///
    /// A node is where its `FDT_BEGIN_NODE` token is and its parent's two cell counts, which say how
    /// wide the numbers in its `reg` are. It is a value that refers into the tree and keeps nothing
    /// else; every question walks the node's tokens again.
    public struct Node {
        /// The cell counts given to the root, which has no parent: no `reg` entry of the root can be
        /// read.
        static var rootParentCells: UInt32 { 0 }

        /// The most cells a number may take and still fit 64 bits.
        static var cellsPerUInt64: UInt32 { 2 }

        /// The name of the list of strings that names the programming models the node is compatible
        /// with, most specific first (DTSpec v0.4, section 2.3.1).
        private static var compatibleName: StaticString { "compatible" }

        /// The name of the string that says whether the device may be used (DTSpec v0.4, section
        /// 2.3.4).
        private static var statusName: StaticString { "status" }

        /// The value of `status` that marks a device as operational (DTSpec v0.4, Table 2.4).
        private static var operationalStatus: StaticString { "okay" }

        /// The name of the list of (address, size) pairs of the node's resources in its parent's
        /// address space (DTSpec v0.4, section 2.3.6).
        private static var registersName: StaticString { "reg" }

        /// The name of the number of cells an address takes in the `reg` of the node's children
        /// (DTSpec v0.4, section 2.3.5).
        private static var addressCellsName: StaticString { "#address-cells" }

        /// The name of the number of cells a size takes in the `reg` of the node's children (DTSpec
        /// v0.4, section 2.3.5).
        private static var sizeCellsName: StaticString { "#size-cells" }

        /// The `#address-cells` a reader assumes when a node with children does not give one (DTSpec
        /// v0.4, section 2.3.5).
        private static var defaultAddressCells: UInt32 { 2 }

        /// The `#size-cells` a reader assumes when a node with children does not give one (DTSpec
        /// v0.4, section 2.3.5).
        private static var defaultSizeCells: UInt32 { 1 }

        /// The name of the string that says what kind of device the node is (DTSpec v0.4, section
        /// 2.3.13).
        private static var deviceTypeName: StaticString { "device_type" }

        /// The `device_type` of a node that describes physical memory (DTSpec v0.4, section 3.4).
        private static var memoryDeviceType: StaticString { "memory" }

        /// The tree the node is in.
        let tree: DeviceTree

        /// Where the node's `FDT_BEGIN_NODE` token is, in bytes from the start of the blob.
        let offset: Int

        /// The parent's `#address-cells`: how many cells an address takes in this node's `reg`.
        let parentAddressCells: UInt32

        /// The parent's `#size-cells`: how many cells a size takes in this node's `reg`.
        let parentSizeCells: UInt32

        /// The node's name with its unit address, such as "pl011@9000000". The root's name is empty
        /// (DTSpec v0.4, sections 2.2.1 and 5.4.1).
        public var name: Text {
            Text(tree: tree, start: offset + DeviceTree.wordByteCount)
        }

        /// The node's children, in the blob's order.
        public var children: Children {
            Children(
                tree: tree,
                cursor: firstInnerToken,
                addressCells: property(Self.addressCellsName)?.cell(0) ?? Self.defaultAddressCells,
                sizeCells: property(Self.sizeCellsName)?.cell(0) ?? Self.defaultSizeCells
            )
        }

        /// Whether the node may be used: it has no `status`, or its `status` is "okay" (DTSpec v0.4,
        /// section 2.3.4).
        public var isEnabled: Bool {
            guard let status = property(Self.statusName) else {
                return true
            }

            return status.containsString(Self.operationalStatus)
        }

        /// Whether the node describes physical memory: its `device_type` is "memory" (DTSpec v0.4,
        /// section 3.4).
        var isMemory: Bool {
            property(Self.deviceTypeName)?.containsString(Self.memoryDeviceType) ?? false
        }

        /// The offset of the first token inside the node, after its name.
        private var firstInnerToken: Int {
            tree.offsetAfterToken(at: offset)
        }

        /// The property called `name`, or nil when the node has none.
        public func property(_ name: StaticString) -> Property? {
            var cursor = firstInnerToken
            while true {
                switch Token(rawValue: tree.word(at: cursor)) {
                case .property:
                    let property = Property(tree: tree, offset: cursor)
                    if property.name == name {
                        return property
                    }
                case .noOperation:
                    break
                default:
                    // A node's properties come before its children, so any other token ends them
                    // (DTSpec v0.4, section 5.4.2).
                    return nil
                }

                cursor = tree.offsetAfterToken(at: cursor)
            }
        }

        /// Whether `compatible` lists `name` (DTSpec v0.4, section 2.3.1).
        public func isCompatible(with name: StaticString) -> Bool {
            property(Self.compatibleName)?.containsString(name) ?? false
        }

        /// Entry `index` of `reg`, read with the parent's `#address-cells` and `#size-cells`, in the
        /// parent's address space (DTSpec v0.4, sections 2.3.5 and 2.3.6).
        ///
        /// Nil when there is no `reg`, no such entry, or when the address or the size takes more than
        /// two cells and so does not fit 64 bits. A parent whose `#size-cells` is 0 gives entries
        /// whose size is 0.
        public func registerBlock(_ index: Int) -> (start: UInt64, byteCount: UInt64)? {
            guard
                parentAddressCells <= Self.cellsPerUInt64, parentSizeCells <= Self.cellsPerUInt64,
                let registers = property(Self.registersName)
            else {
                return nil
            }

            let entryCellCount = Int(parentAddressCells + parentSizeCells)
            guard entryCellCount > 0, index >= 0, index < registers.cellCount / entryCellCount else {
                return nil
            }

            let firstCell = index * entryCellCount
            guard
                let start = registers.number(atCell: firstCell, cellCount: parentAddressCells),
                let byteCount = registers.number(
                    atCell: firstCell + Int(parentAddressCells), cellCount: parentSizeCells)
            else {
                return nil
            }

            return (start, byteCount)
        }
    }

    /// One property: a name and a value of bytes.
    ///
    /// The value's meaning is the property's own: cells, strings, or bytes. Each way of reading it is
    /// checked against the value's length and answers nil, or false, past its end.
    public struct Property {
        /// Where the value's length is, in bytes after the `FDT_PROP` token (DTSpec v0.4, section
        /// 5.4.1, `len`).
        static var lengthOffset: Int { 4 }

        /// Where the offset of the property's name in the strings block is, in bytes after the
        /// `FDT_PROP` token (DTSpec v0.4, section 5.4.1, `nameoff`).
        static var nameOffsetOffset: Int { 8 }

        /// Where the value starts, in bytes after the `FDT_PROP` token (DTSpec v0.4, section 5.4.1).
        static var valueOffset: Int { 12 }

        /// The tree the property is in.
        let tree: DeviceTree

        /// Where the property's `FDT_PROP` token is, in bytes from the start of the blob.
        let offset: Int

        /// The property's name, from the strings block.
        public var name: Text {
            Text(tree: tree, start: tree.strings.lowerBound + Int(tree.word(at: offset + Self.nameOffsetOffset)))
        }

        /// The length of the value in bytes. 0 for a property that is only present, such as
        /// `dma-coherent` (DTSpec v0.4, section 2.2.4).
        public var byteCount: Int {
            Int(tree.word(at: offset + Self.lengthOffset))
        }

        /// How many whole 32-bit cells the value holds.
        public var cellCount: Int {
            byteCount / DeviceTree.wordByteCount
        }

        /// Where the value starts, in bytes from the start of the blob.
        private var valueStart: Int {
            offset + Self.valueOffset
        }

        /// Cell `index` of the value, big-endian in the blob. Nil when there is no such cell.
        public func cell(_ index: Int) -> UInt32? {
            guard index >= 0, index < cellCount else {
                return nil
            }

            return tree.word(at: valueStart + index * DeviceTree.wordByteCount)
        }

        /// Whether one of the value's NUL-terminated strings is `literal`.
        ///
        /// A string list is the strings one after another, each with its NUL (DTSpec v0.4, section
        /// 2.2.4). Bytes at the end of the value that no NUL ends are not a string.
        public func containsString(_ literal: StaticString) -> Bool {
            let valueEnd = valueStart + byteCount
            var start = valueStart
            while start < valueEnd {
                guard let next = tree.offsetAfterString(at: start, limit: valueEnd) else {
                    return false
                }

                if Text(tree: tree, start: start) == literal {
                    return true
                }

                start = next
            }

            return false
        }

        /// The number that `cellCount` cells make, starting at cell `index`, most significant cell
        /// first. Nil when the cells run past the value or more than two are asked for.
        func number(atCell index: Int, cellCount: UInt32) -> UInt64? {
            guard cellCount <= Node.cellsPerUInt64 else {
                return nil
            }

            var value: UInt64 = 0
            for position in 0..<Int(cellCount) {
                guard let cell = cell(index + position) else {
                    return nil
                }

                value = value << UInt32.bitWidth | UInt64(cell)
            }

            return value
        }
    }

    /// A NUL-terminated string inside the blob: a node's name, a property's name, or a string of a
    /// value.
    ///
    /// Only made for a string whose NUL the reader has found inside its block, so reading it never
    /// runs past the blob.
    public struct Text {
        /// A sink that compares the bytes written to it with the text's, one at a time, instead of
        /// storing them.
        ///
        /// Writing a literal into it walks the literal's bytes with the loop in ``ByteSink``, so the
        /// comparison reads nothing through a pointer of its own.
        private struct Comparison: ByteSink {
            /// The text being compared.
            let text: Text

            /// The offset of the text's byte the next written byte is compared with.
            var cursor: Int

            /// Whether every byte so far matched.
            var matches = true

            init(text: Text) {
                self.text = text
                self.cursor = text.start
            }

            /// Compares one byte of the literal with the next byte of the text. Stops at the text's
            /// NUL, so a longer literal never reads past the string.
            mutating func write(_ byte: UInt8) {
                guard matches else {
                    return
                }

                let textByte = text.tree.source.byte(at: cursor)
                if textByte == 0 || textByte != byte {
                    matches = false
                    return
                }

                cursor += 1
            }
        }

        /// The tree the string is in.
        let tree: DeviceTree

        /// Where the string's first byte is, in bytes from the start of the blob.
        let start: Int

        /// Whether the string is exactly `literal`: the same bytes, and no more.
        public static func == (text: Text, literal: StaticString) -> Bool {
            var comparison = Comparison(text: text)
            comparison.write(literal)

            return comparison.matches && text.tree.source.byte(at: comparison.cursor) == 0
        }

        /// Writes the string's bytes, without its NUL.
        public func write<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
            var cursor = start
            while true {
                let byte = tree.source.byte(at: cursor)
                if byte == 0 {
                    return
                }

                sink.write(byte)
                cursor += 1
            }
        }
    }

    /// A node's children, one at a time, in the blob's order: `while let child = children.next()`.
    ///
    /// An iterator and not a `Sequence`: Embedded Swift's `Sequence` brings in an allocating array
    /// type, which the kernel's `-no-allocations` rejects.
    public struct Children: IteratorProtocol {
        /// The tree the children are in.
        let tree: DeviceTree

        /// The offset of the next token to look at: a property, a child, or the parent's end.
        var cursor: Int

        /// The parent's `#address-cells`, given to every child.
        let addressCells: UInt32

        /// The parent's `#size-cells`, given to every child.
        let sizeCells: UInt32

        /// The next child, or nil once the parent's `FDT_END_NODE` is reached.
        public mutating func next() -> Node? {
            while true {
                switch Token(rawValue: tree.word(at: cursor)) {
                case .beginNode:
                    let node = Node(
                        tree: tree,
                        offset: cursor,
                        parentAddressCells: addressCells,
                        parentSizeCells: sizeCells
                    )
                    cursor = tree.offsetAfterNode(beginningAt: cursor)
                    return node
                case .property, .noOperation:
                    cursor = tree.offsetAfterToken(at: cursor)
                default:
                    return nil
                }
            }
        }
    }
}
