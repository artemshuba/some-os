/// One row of a node above the leaves: a node under it, and the least key there.
struct BranchRow<Key: TreeKey>: Equatable, Sendable {
    /// The least key under the child.
    let key: Key

    /// The child.
    let child: StoredLink
}
