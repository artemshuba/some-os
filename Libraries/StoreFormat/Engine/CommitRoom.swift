/// How much room a commit needs, and what it may take of the blocks that are kept for making room.
///
/// A store that is full must still let things be removed, or it would stay full. So a commit that only
/// removes names may go into the working reserve, and one that removes a single name into the last one
/// too. When there is no room to keep the revision before such a commit among the older ones, that goes.
struct CommitRoom {
    /// What a commit does.
    enum Kind {
        /// It stores something, or goes back to older entries.
        case ordinary

        /// It removes entries of the newest revision, and does nothing else.
        case removal

        /// It removes one entry that is there, and does nothing else.
        case lastRemoval
    }

    /// What it does.
    let kind: Kind

    /// The blocks of the nodes it writes whatever happens.
    let blockCount: Int

    /// The blocks of those that keep the revision before it.
    let historyBlockCount: Int

    /// Whether the revision before it is kept among the older ones, in a store of `layout` that has
    /// `freeBlockCount` blocks free.
    ///
    /// - Throws: ``StoreFailure/full(needing:)`` when there is no room for it even without.
    func keepsRevisionBefore(
        with freeBlockCount: Int,
        in layout: StoreLayout
    ) throws(StoreFailure) -> Bool {
        let whole = blockCount + historyBlockCount

        guard kind != .ordinary else {
            let needed = whole + layout.workingReserve + StoreLayout.emergencyReserve

            guard needed <= freeBlockCount else {
                throw .full(needing: needed)
            }

            return true
        }

        if whole + StoreLayout.emergencyReserve <= freeBlockCount {
            return true
        }

        let needed = blockCount + (kind == .lastRemoval ? 0 : StoreLayout.emergencyReserve)

        guard needed <= freeBlockCount else {
            throw .full(needing: needed)
        }

        return false
    }
}
