import _Concurrency

/// Making edits to a tree: reads the nodes they reach, writes the ones that differ, and leaves every
/// node but the root at least half full.
///
/// It goes through the keys once, in order, so it holds few nodes at a time, however many the edits
/// reach.
enum TreeRewrite<Row: TreeRow> {
    /// A child of a node being written.
    private enum Child {
        /// One of the old tree's, as it is; every key under it is before `end`.
        case kept(BranchRow<Row.Key>, end: Row.Key?)

        /// A new one, in memory yet. It may hold more than one node does, or be short, or even be of a
        /// lower level, when that is all that is left of a whole child.
        case made(TreeNode<Row>)
    }

    /// The root of the tree under `root` after `edits`, which are in order; nil when no row is left.
    ///
    /// - Throws: ``StoreFailure/full(needing:)`` and what reading and writing objects throws.
    static func root<Medium: StoreMedium & ~Copyable>(
        after edits: [TreeEdit<Row>],
        of root: StoredLink?,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> StoredLink? {
        let old = try await old(root, in: space)

        guard let top = try await changed(old, at: .root, by: edits[...], in: &space) else {
            return root
        }

        return try await placeRoot(top, in: &space)
    }

    /// The root of the tree under `root` with `last` in place of the row of its key and of all after it.
    ///
    /// - Throws: What ``root(after:of:in:)`` throws.
    static func root<Medium: StoreMedium & ~Copyable>(
        endingWith last: Row,
        of root: StoredLink?,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> StoredLink? {
        let old = try await old(root, in: space)
        return try await placeRoot(try await cut(old, at: .root, endingWith: last, in: &space), in: &space)
    }

    /// Writes `node` as the root of a tree, with as many levels above it as it takes, and returns the root;
    /// nil when no row is left.
    private static func placeRoot<Medium: StoreMedium & ~Copyable>(
        _ node: TreeNode<Row>,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> StoredLink? {
        var top = node

        while top.count > top.capacity {
            guard top.height < TreeNode<Row>.maximumHeight else {
                // No store is as large as a tree of this height.
                throw .full(needing: .max)
            }

            var rows: [BranchRow<Row.Key>] = []
            try await place(top, into: &rows, in: &space)
            top = .branch(height: top.height + 1, rows)
        }

        // A root with one child is none.
        if case .branch(_, let rows) = top, rows.count == 1 {
            return rows.first?.child
        }

        return top.count == 0 ? nil : try await space.place(top.encoded())
    }

    /// The node `root` names, or an empty leaf.
    private static func old<Medium: StoreMedium & ~Copyable>(
        _ root: StoredLink?,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) -> TreeNode<Row> {
        guard let root else {
            return .leaf([])
        }

        return try await StoredTree<Row>.node(root, at: .root, in: space)
    }

    /// `node`, which stands at `position`, after `edits`; nil when they change nothing.
    ///
    /// What comes back may be empty, short, too large for one object, or of a lower level when so little
    /// is left. Every node under it is written, and as full as it must be.
    private static func changed<Medium: StoreMedium & ~Copyable>(
        _ node: TreeNode<Row>,
        at position: TreePosition<Row.Key>,
        by edits: ArraySlice<TreeEdit<Row>>,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> TreeNode<Row>? {
        guard case .branch(let height, let children) = node else {
            return changedLeaf(node, by: edits)
        }

        var rows: [BranchRow<Row.Key>] = []
        var held: Child?
        var isChanged = false

        for (index, own) in edits.split(among: children) {
            let place = position.child(index, of: children, height: height)
            var child = Child.kept(children[index], end: place.end)

            if !own.isEmpty {
                let old = try await StoredTree<Row>.node(children[index].child, at: place, in: space)

                if let new = try await changed(old, at: place, by: own, in: &space) {
                    isChanged = true
                    child = .made(new)
                }
            }

            if case .made(let new) = child, new.count == 0 {
                continue
            }

            if let before = held {
                held = try await follow(before, with: child, height: height - 1, into: &rows, in: &space)
            } else {
                held = child
            }
        }

        guard isChanged else {
            return nil
        }

        guard let held else {
            return .leaf([])
        }

        // The only child left, and no neighbor here to fill it up: the caller has some.
        if rows.isEmpty, case .made(let lone) = held, !isWhole(held, height: height - 1) {
            return lone
        }

        try await place(held, into: &rows, in: &space)
        return .branch(height: height, rows)
    }

    /// `node`, which stands at `position`, with `last` in place of the row of its key and of all after it.
    ///
    /// What comes back may be short, or of a lower level, as from ``changed(_:at:by:in:)``.
    private static func cut<Medium: StoreMedium & ~Copyable>(
        _ node: TreeNode<Row>,
        at position: TreePosition<Row.Key>,
        endingWith last: Row,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> TreeNode<Row> {
        guard case .branch(let height, let children) = node else {
            return changedLeaf(node, endingWith: last)
        }

        let index = children.lastIndex { $0.key <= last.key } ?? 0
        let place = position.child(index, of: children, height: height)
        let old = try await StoredTree<Row>.node(children[index].child, at: place, in: space)
        let new = try await cut(old, at: place, endingWith: last, in: &space)

        // The only child left, and no neighbor here to fill it up: the caller has some.
        if index == 0 && !isWhole(.made(new), height: height - 1) {
            return new
        }

        var rows = Array(children[..<max(0, index - 1)])
        var held = Child.made(new)

        if index > 0 {
            let before = Child.kept(children[index - 1], end: children[index].key)
            held = try await follow(before, with: held, height: height - 1, into: &rows, in: &space)
        }

        try await self.place(held, into: &rows, in: &space)
        return .branch(height: height, rows)
    }

    /// The leaf `node` with `last` in place of the row of its key and of all after it.
    private static func changedLeaf(_ node: TreeNode<Row>, endingWith last: Row) -> TreeNode<Row> {
        guard case .leaf(let rows) = node else {
            return node
        }

        return .leaf(rows.prefix { $0.key < last.key } + [last])
    }

    /// The leaf `node` after `edits`; nil when they change nothing.
    private static func changedLeaf(_ node: TreeNode<Row>, by edits: ArraySlice<TreeEdit<Row>>) -> TreeNode<Row>? {
        guard case .leaf(let old) = node else {
            return nil
        }

        var rows: [Row] = []
        var rest = old[...]
        rows.reserveCapacity(old.count + edits.count)

        for edit in edits {
            let before = rest.prefix { $0.key < edit.key }
            rows.append(contentsOf: before)
            rest = rest[before.endIndex...]

            if rest.first?.key == edit.key {
                rest.removeFirst()
            }

            if case .put(let row) = edit {
                rows.append(row)
            }
        }

        rows.append(contentsOf: rest)
        return rows == old ? nil : .leaf(rows)
    }

    // MARK: - Filling nodes up

    /// Whether `child` is a node of `height`, or several, as full as they must be.
    private static func isWhole(_ child: Child, height: Int) -> Bool {
        guard case .made(let node) = child else {
            return true
        }

        return node.height == height && !node.isShort
    }

    /// Takes `next` after `held`, the two being neighbors of `height`: joins them when one of them is
    /// short, and otherwise writes `held` into `rows`. Returns what is held now.
    private static func follow<Medium: StoreMedium & ~Copyable>(
        _ held: Child,
        with next: Child,
        height: Int,
        into rows: inout [BranchRow<Row.Key>],
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> Child {
        if isWhole(held, height: height) && isWhole(next, height: height) {
            try await place(held, into: &rows, in: &space)
            return next
        }

        let left = try await node(held, height: height, in: space)
        let right = try await node(next, height: height, in: space)
        return .made(try await joined(left, right, in: &space))
    }

    /// The node `child` is, read when it is the old tree's.
    private static func node<Medium: StoreMedium & ~Copyable>(
        _ child: Child,
        height: Int,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) -> TreeNode<Row> {
        switch child {
        case .kept(let row, let end):
            return try await StoredTree<Row>.node(
                row.child, at: .below(height: height, first: row.key, end: end), in: space)
        case .made(let node):
            return node
        }
    }

    /// `left` and `right` in one node of the greater of their heights. The rows of a lower one go into the
    /// nodes next to it under the other.
    private static func joined<Medium: StoreMedium & ~Copyable>(
        _ left: TreeNode<Row>,
        _ right: TreeNode<Row>,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> TreeNode<Row> {
        if left.height == right.height {
            return left.joined(with: right)
        }

        let isLeftHigher = left.height > right.height

        guard case .branch(let height, var rows) = isLeftHigher ? left : right,
            let edge = isLeftHigher ? rows.popLast() : rows.first
        else {
            preconditionFailure("a node above another has no child")
        }

        if !isLeftHigher {
            rows.removeFirst()
        }

        let end = isLeftHigher ? nil : rows.first?.key
        let child = try await StoredTree<Row>.node(
            edge.child, at: .below(height: height - 1, first: edge.key, end: end), in: space)
        let filled = try await isLeftHigher ? joined(child, right, in: &space) : joined(left, child, in: &space)

        var placed: [BranchRow<Row.Key>] = []
        try await place(filled, into: &placed, in: &space)
        return .branch(height: height, isLeftHigher ? rows + placed : placed + rows)
    }

    // MARK: - Writing nodes

    /// Adds `child` to `rows`, written first when it is new.
    private static func place<Medium: StoreMedium & ~Copyable>(
        _ child: Child,
        into rows: inout [BranchRow<Row.Key>],
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        switch child {
        case .kept(let row, _):
            rows.append(row)
        case .made(let node):
            try await place(node, into: &rows, in: &space)
        }
    }

    /// Writes `node`, cut into as many as it takes, and adds them to `rows`.
    private static func place<Medium: StoreMedium & ~Copyable>(
        _ node: TreeNode<Row>,
        into rows: inout [BranchRow<Row.Key>],
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        for piece in node.pieces {
            guard let key = piece.firstKey else {
                continue
            }

            rows.append(BranchRow(key: key, child: try await space.place(piece.encoded())))
        }
    }
}
