import _Concurrency

/// Rows in the order of their keys, in a tree of nodes on the disk.
///
/// A tree never changes. Changing its rows writes new nodes from the leaves they are in up to a new
/// root, and shares all others with the tree before, which stays as it was.
struct StoredTree<Row: TreeRow>: Equatable, Sendable {
    /// The node at the top; nil when the tree has no row.
    let root: StoredLink?

    /// The tree under `root`.
    init(root: StoredLink?) {
        self.root = root
    }

    // MARK: - Finding rows

    /// The row of `key`; nil when there is none.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``.
    func row<Medium: StoreMedium & ~Copyable>(
        _ key: Row.Key,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) -> Row? {
        try await leaf(of: key, in: space).rows.first { $0.key == key }
    }

    /// The last row whose key is below `key`; nil when there is none.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``.
    func lastRow<Medium: StoreMedium & ~Copyable>(
        before key: Row.Key,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) -> Row? {
        guard var link = root else {
            return nil
        }

        var position = TreePosition<Row.Key>.root

        while true {
            switch try await Self.node(link, at: position, in: space) {
            case .leaf(let rows):
                return rows.last { $0.key < key }
            case .branch(let height, let children):
                guard let index = children.lastIndex(where: { $0.key < key }) else {
                    return nil
                }

                link = children[index].child
                position = position.child(index, of: children, height: height)
            }
        }
    }

    /// The rows of one leaf that come next after `key`, or the first leaf's when that is nil. Empty when
    /// no row comes after it.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``.
    func rows<Medium: StoreMedium & ~Copyable>(
        after key: Row.Key?,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) -> [Row] {
        let found = try await leaf(of: key, in: space)

        guard let key else {
            return found.rows
        }

        let rows = found.rows.filter { $0.key > key }

        guard rows.isEmpty, let next = found.next else {
            return rows
        }

        return try await leaf(of: next, in: space).rows
    }

    /// The rows of the leaf that has `key`, or would have it, or of the first leaf when that is nil, and
    /// the least key of the leaf after it.
    private func leaf<Medium: StoreMedium & ~Copyable>(
        of key: Row.Key?,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) -> (rows: [Row], next: Row.Key?) {
        guard var link = root else {
            return ([], nil)
        }

        var position = TreePosition<Row.Key>.root

        while true {
            switch try await Self.node(link, at: position, in: space) {
            case .leaf(let rows):
                return (rows, position.end)
            case .branch(let height, let children):
                let index = key.flatMap { key in children.lastIndex { $0.key <= key } } ?? 0
                link = children[index].child
                position = position.child(index, of: children, height: height)
            }
        }
    }

    /// The node that `link` names, which must be what `position` says.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``.
    static func node<Medium: StoreMedium & ~Copyable>(
        _ link: StoredLink,
        at position: TreePosition<Row.Key>,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) -> TreeNode<Row> {
        let object = try await space.object(of: link)

        do {
            return try TreeNode.decoded(object, at: position)
        } catch {
            throw .damaged(block: link.places.primary.block)
        }
    }

    // MARK: - Changing rows

    /// The tree with `edits` made, which are in the order of their keys, one for each. Only nodes that
    /// differ are written, each once but for a few.
    ///
    /// - Precondition: The keys of `edits` ascend: a tree made from others would be whole, and unreadable.
    /// - Throws: ``StoreFailure/full(needing:)`` and what reading and writing objects throws. What was written
    ///   then belongs to nothing.
    func applying<Medium: StoreMedium & ~Copyable>(
        _ edits: [TreeEdit<Row>],
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> StoredTree {
        guard !edits.isEmpty else {
            return self
        }

        precondition(
            edits.indices.dropFirst().allSatisfy { edits[$0 - 1].key < edits[$0].key },
            "a tree's edits are out of the order of their keys")

        return StoredTree(root: try await TreeRewrite<Row>.root(after: edits, of: root, in: &space))
    }

    /// The tree with `last` in place of the row of its key and of all after it. It reads and writes the nodes
    /// above that row and beside them alone, however many rows go.
    ///
    /// - Precondition: The tree has a row of that key.
    /// - Throws: What ``applying(_:in:)`` throws.
    func ending<Medium: StoreMedium & ~Copyable>(
        with last: Row,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> StoredTree {
        StoredTree(root: try await TreeRewrite<Row>.root(endingWith: last, of: root, in: &space))
    }

    /// The most nodes that ``applying(_:in:)`` writes for `edits`, and ``ending(with:in:)`` for the one of its
    /// row's key.
    ///
    /// `putCount` says how many of them may add a row, when it is known before the rows are: each edit then
    /// stands for its key alone.
    ///
    /// - Throws: What reading objects throws.
    func nodeCount<Medium: StoreMedium & ~Copyable>(
        toApply edits: [TreeEdit<Row>],
        puttingAtMost putCount: Int? = nil,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) -> Int {
        guard !edits.isEmpty else {
            return 0
        }

        var plan = TreePlan<Row>()

        if let root {
            try await plan.touch(root, at: .root, by: edits[...], in: space)
        }

        return plan.nodeCount(puts: putCount ?? edits.reduce(0) { $0 + ($1.isPut ? 1 : 0) })
    }
}
