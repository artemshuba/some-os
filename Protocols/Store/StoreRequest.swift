import SwiftOS

/// A client's request for a session on its collection, over the channel that is its right to it.
public struct StoreRequest: ~Copyable, Transferable {
    /// What the session is for.
    public let access: StoreAccess

    /// Where the storage domain answers.
    public let reply: Sender<StoreReply>

    /// A request for a session for `access`, answered on `reply`.
    public init(_ access: StoreAccess, replyingOn reply: consuming Sender<StoreReply>) {
        self.access = access
        self.reply = reply
    }

    /// A request carries the capability of its answer's sender.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { request, visit in
            Sender<StoreReply>.transferWitness.visitSlots(request.reply, visit)
        }
    }
}
