import _Concurrency

/// How many nodes a change to a tree can write, found before anything is written: a commit that does not
/// fit must be refused whole.
struct TreePlan<Row: TreeRow> {
    /// How many nodes the edits reach at each level, the leaves first.
    private var touchedCounts: [Int] = []

    /// Notes that `edits` reach the node that `link` names, at `position`, and the nodes they reach under
    /// it. Reads no leaf but a root.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``.
    mutating func touch<Medium: StoreMedium & ~Copyable>(
        _ link: StoredLink,
        at position: TreePosition<Row.Key>,
        by edits: ArraySlice<TreeEdit<Row>>,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        let node = try await StoredTree<Row>.node(link, at: position, in: space)
        note(1, atHeight: node.height)

        guard case .branch(let height, let children) = node else {
            return
        }

        for (index, own) in edits.split(among: children) where !own.isEmpty {
            if height == 1 {
                note(1, atHeight: 0)
            } else {
                try await touch(
                    children[index].child, at: position.child(index, of: children, height: height), by: own,
                    in: space)
            }
        }
    }

    /// The most nodes written for edits of which `puts` may add a row.
    ///
    /// At each level a reached node becomes itself and the neighbor it is joined with when it has become
    /// short, or the two halves it is cut into when it has too many rows; what is added to it beyond that
    /// fills nodes of its own. A level gains at most the nodes cut from the one below.
    func nodeCount(puts: Int) -> Int {
        var total = 0
        var added = puts
        var topCount = 1

        for height in touchedCounts.indices {
            let touched = touchedCounts[height]
            let isRoot = height == touchedCounts.count - 1
            let capacity = height == 0 ? Row.leafCapacity : Row.branchCapacity
            let cut = min(touched, added) + added / capacity
            topCount = touched + (isRoot ? cut : touched + added / capacity)
            total += topCount
            added = cut
        }

        // An empty tree, or one whose root was cut, gets levels above.
        if touchedCounts.isEmpty {
            topCount = (puts + Row.leafCapacity - 1) / Row.leafCapacity
            total = topCount
        }

        while topCount > 1 && puts > 0 {
            topCount = (topCount + Row.branchCapacity - 1) / Row.branchCapacity
            total += topCount
        }

        return total
    }

    /// Adds `count` to the nodes reached at `height`.
    private mutating func note(_ count: Int, atHeight height: Int) {
        while touchedCounts.count <= height {
            touchedCounts.append(0)
        }

        touchedCounts[height] += count
    }
}

extension ArraySlice {
    /// The edits that each of `children` has under it: for each child in order, its place and its edits.
    /// Those before the first child's least key are the first child's.
    func split<Row: TreeRow>(
        among children: [BranchRow<Row.Key>]
    ) -> [(index: Int, edits: ArraySlice)] where Element == TreeEdit<Row> {
        var rest = self
        return children.indices.map { index in
            let end = index + 1 < children.count ? children[index + 1].key : nil
            let own = end.map { end in rest.prefix { $0.key < end } } ?? rest
            rest = rest[own.endIndex...]
            return (index, own)
        }
    }
}
