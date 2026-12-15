/// What a walk knows of one block, in two bits.
///
/// An object is known by the first block of its first copy. Its other blocks, and those of its second
/// copy, are ``protected`` or ``tentative`` from the moment the object is found: no walk starts at them.
enum BlockMark: Equatable, Sendable {
    /// Nothing that was found lies there.
    case unseen

    /// The first block of an object that was found and whose links were not all followed yet.
    case pending

    /// Something lies there that stays.
    case protected

    /// Only the older revision lies there that is being tried, which may go again.
    case tentative
}
