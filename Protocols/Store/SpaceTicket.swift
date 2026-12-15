import SwiftOS

/// What a client that found the store full waits with, while the storage domain makes room
/// (``Store/waitForSpace(_:)``).
///
/// It holds no room and gives no right: whoever comes first takes what there is, so a client that waited asks
/// again, and may be refused again.
public struct SpaceTicket: Equatable, Transferable, BitwiseCopyable {
    /// How many of the store's blocks have to be free for what was refused.
    public let neededBlockCount: Int

    /// How many the transaction had stored objects in before. When it is over by the time its client waits, the
    /// client has all of that to store again, and as many more have to be free.
    public let storedBlockCount: Int

    /// The ticket of a transaction that stored `storedBlockCount` blocks, to wait with until
    /// `neededBlockCount` are free.
    public init(neededBlockCount: Int, storedBlockCount: Int) {
        self.neededBlockCount = neededBlockCount
        self.storedBlockCount = storedBlockCount
    }
}
