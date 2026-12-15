import SwiftOS

/// A client's request for a session on its collection, about its revisions, or to wait for room in the
/// store, over the channel that is its right to the collection.
public struct StoreRequest: ~Copyable, Transferable {
    /// What the client wants.
    public let access: StoreAccess

    /// The revision to read, or to look before; nil for the newest, and for a session that writes, which
    /// starts from that.
    public let revision: UInt64?

    /// What the client waits with for room; nil when it wants something else.
    public let ticket: SpaceTicket?

    /// Where the storage domain answers.
    public let reply: Sender<StoreReply>

    /// A request for `access`, of `revision` when that is given, answered on `reply`.
    public init(_ access: StoreAccess, revision: UInt64? = nil, replyingOn reply: consuming Sender<StoreReply>) {
        self.access = access
        self.revision = revision
        ticket = nil
        self.reply = reply
    }

    /// A request to answer on `reply` once there is room, or will be none, for what `ticket` was given for.
    public init(waitingWith ticket: SpaceTicket, replyingOn reply: consuming Sender<StoreReply>) {
        access = .waitForSpace
        revision = nil
        self.ticket = ticket
        self.reply = reply
    }

    /// A request carries the capability of its answer's sender.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { request, visit in
            Sender<StoreReply>.transferWitness.visitSlots(request.reply, visit)
        }
    }
}
