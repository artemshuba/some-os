import Store

/// What the author goes on with once its commit is done for certain.
struct SettledCommit: ~Copyable {
    /// The right to the collection, served by the storage domain that told.
    let store: Store

    /// The right to the author's diary, served by the same one.
    let diary: Store

    /// The newest revision there, the one the commit made.
    let snapshot: Snapshot
}
