extension DeviceTree {
    /// One node: a device, a bus, or a group of settings.
    ///
    /// A node is where its `FDT_BEGIN_NODE` token is and its parent's two cell counts, which say how
    /// wide the numbers in its `reg` are. It is a value that refers into the tree and keeps nothing
    /// else; every question walks the node's tokens again.
    public struct Node {
        /// Only a missing property permits the defaults for status and cell counts.
        private enum Lookup {
            case absent
            case unique(Property)
            case duplicate
        }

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
        let parentAddressCells: UInt32?

        /// The parent's `#size-cells`: how many cells a size takes in this node's `reg`.
        let parentSizeCells: UInt32?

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
                addressCells: cellWidth(Self.addressCellsName, fallback: Self.defaultAddressCells),
                sizeCells: cellWidth(Self.sizeCellsName, fallback: Self.defaultSizeCells)
            )
        }

        /// Whether the node may be used: it has no `status`, or its `status` is "okay" (DTSpec v0.4,
        /// section 2.3.4).
        public var isEnabled: Bool {
            switch lookup(Self.statusName) {
            case .absent: true
            case .unique(let status): status.isString(Self.operationalStatus)
            case .duplicate: false
            }
        }

        /// Whether the node describes physical memory: its `device_type` is "memory" (DTSpec v0.4,
        /// section 3.4).
        var isMemory: Bool {
            property(Self.deviceTypeName)?.isString(Self.memoryDeviceType) ?? false
        }

        /// The offset of the first token inside the node, after its name.
        private var firstInnerToken: Int {
            tree.offsetAfterToken(at: offset)
        }

        /// The property called `name`, or nil when absent or ambiguous.
        public func property(_ name: StaticString) -> Property? {
            guard case .unique(let property) = lookup(name) else {
                return nil
            }

            return property
        }

        /// Each explicit cell count must be exactly one u32 (DTSpec v0.4, section 2.3.5).
        private func cellWidth(_ name: StaticString, fallback: UInt32) -> UInt32? {
            switch lookup(name) {
            case .absent: fallback
            case .unique(let width): width.byteCount == DeviceTree.wordByteCount ? width.cell(0) : nil
            case .duplicate: nil
            }
        }

        private func lookup(_ name: StaticString) -> Lookup {
            var result = Lookup.absent
            var cursor = firstInnerToken
            while true {
                switch Token(rawValue: tree.word(at: cursor)) {
                case .property:
                    let property = Property(tree: tree, offset: cursor)
                    if property.name == name {
                        guard case .absent = result else {
                            return .duplicate
                        }
                        result = .unique(property)
                    }
                case .noOperation:
                    break
                default:
                    // A node's properties come before its children, so any other token ends them
                    // (DTSpec v0.4, section 5.4.2).
                    return result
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
        /// Nil for a missing entry, a partial record anywhere in `reg`, a duplicate property,
        /// or a malformed width or one greater than two cells. A parent whose `#size-cells` is 0
        /// gives entries whose size is 0.
        public func registerBlock(_ index: Int) -> (start: UInt64, byteCount: UInt64)? {
            guard
                let parentAddressCells, let parentSizeCells,
                parentAddressCells <= Self.cellsPerUInt64, parentSizeCells <= Self.cellsPerUInt64,
                let registers = property(Self.registersName)
            else {
                return nil
            }

            let entryCellCount = Int(parentAddressCells + parentSizeCells)
            guard
                entryCellCount > 0, registers.byteCount % (entryCellCount * DeviceTree.wordByteCount) == 0,
                index >= 0, index < registers.cellCount / entryCellCount
            else {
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

        /// Whether the entire value is one NUL-terminated string (DTSpec v0.4, section 2.2.4).
        public func isString(_ literal: StaticString) -> Bool {
            byteCount == literal.utf8CodeUnitCount + 1 && containsString(literal)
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

    /// A node's children, one at a time, in the blob's order: `while let child = children.next()`.
    ///
    /// An iterator and not a `Sequence`: Embedded Swift's `Sequence` brings in an allocating array
    /// type, and the device tree is read in early boot, before the kernel heap exists.
    public struct Children: IteratorProtocol {
        /// The tree the children are in.
        let tree: DeviceTree

        /// The offset of the next token to look at: a property, a child, or the parent's end.
        var cursor: Int

        /// The parent's `#address-cells`, given to every child.
        let addressCells: UInt32?

        /// The parent's `#size-cells`, given to every child.
        let sizeCells: UInt32?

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
