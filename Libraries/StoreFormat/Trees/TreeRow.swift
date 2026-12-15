/// One row of a tree's leaves: a key, what belongs to it, and at most one link.
///
/// Part of the store's format on the disk: what a row writes, in which order, never changes.
protocol TreeRow: Equatable, Sendable {
    /// What the rows are in the order of.
    associatedtype Key: TreeKey

    /// What the tree's nodes say they hold.
    static var schema: Schema { get }

    /// The bytes a row takes in the payload, its key's included.
    static var encodedByteCount: Int { get }

    /// The row's key, of which a tree has one row.
    var key: Key { get }

    /// The row `decoder` reads.
    ///
    /// - Throws: ``ObjectError/damaged`` when there is none.
    init(from decoder: inout LinkedDecoder) throws(ObjectError)

    /// Writes the row to `encoder`.
    func encode(into encoder: inout LinkedEncoder)
}

extension TreeRow {
    /// The most rows of a leaf, when each has its link.
    static var leafCapacity: Int { TreeNode<Self>.capacity(forRowsOf: encodedByteCount) }

    /// The most children of a node above the leaves.
    static var branchCapacity: Int { TreeNode<Self>.capacity(forRowsOf: Key.encodedByteCount) }
}
