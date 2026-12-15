/// The newest revisions of all collections, as one commit of a client left them.
///
/// A store keeps two, whatever it published since to make room: the current one, and the one before the
/// last commit.
struct UserState: Equatable, Sendable {
    /// The publication that commit was.
    let generation: UInt64

    /// The root that leads to the collections.
    let heads: StoredLink
}
