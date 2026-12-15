/// Where in a tree a node was found, which says what it must be.
enum TreePosition<Key: TreeKey>: Sendable {
    /// At the top: any height, and as few rows as it likes, but not one child alone.
    case root

    /// Under a node that says its least key is `first`, and that the next child's is `end`, or that it is
    /// the last.
    case below(height: Int, first: Key, end: Key?)

    /// The least key after everything under the node; nil when nothing is after it.
    var end: Key? {
        guard case .below(_, _, let end) = self else {
            return nil
        }

        return end
    }

    /// The least key after everything under child `index` of the node here, whose children are
    /// `children`.
    func end(ofChild index: Int, of children: [BranchRow<Key>]) -> Key? {
        index + 1 < children.count ? children[index + 1].key : end
    }

    /// Where child `index` of the node of `height` here stands, whose children are `children`.
    func child(_ index: Int, of children: [BranchRow<Key>], height: Int) -> TreePosition {
        .below(height: height - 1, first: children[index].key, end: end(ofChild: index, of: children))
    }

    /// Whether `node` may stand there.
    func admits<Row: TreeRow>(_ node: TreeNode<Row>) -> Bool where Row.Key == Key {
        guard let first = node.firstKey, node.count <= node.capacity else {
            return false
        }

        switch self {
        case .root:
            return node.height == 0 || node.count > 1
        case .below(let height, let least, let end):
            return node.height == height && first == least && !node.isShort && node.ends(before: end)
        }
    }
}

extension TreeNode {
    /// Whether its last row or child comes before `key`; true when that is nil.
    fileprivate func ends(before key: Row.Key?) -> Bool {
        guard let key else {
            return true
        }

        switch self {
        case .leaf(let rows):
            return rows.last.map { $0.key < key } ?? true
        case .branch(_, let rows):
            return rows.last.map { $0.key < key } ?? true
        }
    }
}
