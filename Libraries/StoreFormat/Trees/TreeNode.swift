/// A node of a tree: the rows of a leaf, or the children of a node above.
///
/// In memory it may hold more than one object does, until it is cut into nodes that fit.
///
/// Part of the store's format on the disk: never change how a node is written.
enum TreeNode<Row: TreeRow>: Equatable, Sendable {
    /// The rows themselves.
    case leaf([Row])

    /// The nodes under it; `height` is how many levels lie below, from 1 up.
    case branch(height: Int, [BranchRow<Row.Key>])

    /// The greatest height of a root: 16 nodes from it to a leaf.
    static var maximumHeight: Int { 15 }

    /// The bytes before the rows in the payload: the height and the number of rows, 16 bits each, and 32
    /// bits of zero.
    private static var prefixByteCount: Int { 8 }

    /// The levels below it: 0 for a leaf.
    var height: Int {
        switch self {
        case .leaf:
            return 0
        case .branch(let height, _):
            return height
        }
    }

    /// How many rows or children it has.
    var count: Int {
        switch self {
        case .leaf(let rows):
            return rows.count
        case .branch(_, let rows):
            return rows.count
        }
    }

    /// The least key in it; nil when it is empty.
    var firstKey: Row.Key? {
        switch self {
        case .leaf(let rows):
            return rows.first?.key
        case .branch(_, let rows):
            return rows.first?.key
        }
    }

    /// The most rows or children of one object.
    var capacity: Int { height == 0 ? Row.leafCapacity : Row.branchCapacity }

    /// Whether it has fewer rows than any node but a root may.
    var isShort: Bool { count < capacity / 2 }

    /// The node in pieces that each fit an object, and, when there are more than one, are none of them
    /// short.
    var pieces: [TreeNode] {
        let pieceCount = max(1, (count + capacity - 1) / capacity)
        return (0..<pieceCount).map { piece in
            let range = piece * count / pieceCount..<(piece + 1) * count / pieceCount

            switch self {
            case .leaf(let rows):
                return .leaf(Array(rows[range]))
            case .branch(let height, let rows):
                return .branch(height: height, Array(rows[range]))
            }
        }
    }

    /// The most rows of `byteCount` bytes, each with a link, that fit an object of one block.
    static func capacity(forRowsOf byteCount: Int) -> Int {
        let room = StoreGeometry.blockByteCount - ObjectHeader.byteCount - ObjectSeal.byteCount - prefixByteCount
        return room / (byteCount + Digest.byteCount + LocationPair.byteCount)
    }

    /// The rows of both, `self`'s before those of `other`.
    ///
    /// - Precondition: both have one height, and every key of `other` is above those of `self`.
    func joined(with other: TreeNode) -> TreeNode {
        switch (self, other) {
        case (.leaf(let rows), .leaf(let others)):
            return .leaf(rows + others)
        case (.branch(let height, let rows), .branch(let otherHeight, let others)) where height == otherHeight:
            return .branch(height: height, rows + others)
        default:
            preconditionFailure("nodes of two heights are joined")
        }
    }

    // MARK: - On the disk

    /// The object that holds the node.
    func encoded() -> StoreObject {
        var encoder = LinkedEncoder()
        encoder.write(UInt16(height))
        encoder.write(UInt16(count))
        encoder.write(0 as UInt32)

        switch self {
        case .leaf(let rows):
            for row in rows {
                row.encode(into: &encoder)
            }
        case .branch(_, let rows):
            for row in rows {
                row.key.encode(into: &encoder)
                encoder.write(row.child)
            }
        }

        return StoreObject(schema: Row.schema, encoder)
    }

    /// The node `object` holds, at the place in a tree that `position` says.
    ///
    /// - Throws: ``ObjectError/damaged`` when it has another height or too few or many rows, when its
    ///   keys are out of order or outside the ones the nodes around it leave, or when it is no node of
    ///   such a tree.
    static func decoded(_ object: StoreObject, at position: TreePosition<Row.Key>) throws(ObjectError) -> TreeNode {
        var decoder = try object.decoder(of: Row.schema)
        let height = Int(try decoder.readInteger(as: UInt16.self))
        let count = Int(try decoder.readInteger(as: UInt16.self))

        guard try decoder.readInteger(as: UInt32.self) == 0, height <= maximumHeight else {
            throw .damaged
        }

        let node = try rows(count: count, height: height, from: &decoder)
        try decoder.finish()

        guard position.admits(node) else {
            throw .damaged
        }

        return node
    }

    /// The `count` rows or children of a node of `height`, their keys in order.
    private static func rows(
        count: Int,
        height: Int,
        from decoder: inout LinkedDecoder
    ) throws(ObjectError) -> TreeNode {
        var last: Row.Key?
        var rows: [Row] = []
        var children: [BranchRow<Row.Key>] = []

        for _ in 0..<count {
            let key: Row.Key

            if height == 0 {
                let row = try Row(from: &decoder)
                key = row.key
                rows.append(row)
            } else {
                key = try Row.Key(from: &decoder)
                children.append(BranchRow(key: key, child: try decoder.readLink()))
            }

            if let last, last >= key {
                throw .damaged
            }

            last = key
        }

        return height == 0 ? .leaf(rows) : .branch(height: height, children)
    }
}
