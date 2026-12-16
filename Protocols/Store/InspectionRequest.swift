import SwiftOS

/// An inspector's request for a scrub of the whole store, over the channel that is its right to ask for one.
public struct InspectionRequest: ~Copyable, Transferable {
    /// Where the storage domain answers.
    public let reply: Sender<InspectionReply>

    /// What nothing is ever sent on: once the inspector drops the other end, it waits no more, and the scrub ends.
    public let wish: Receiver<Bool>

    /// A request answered on `reply`, for as long as the other end of `wish` is there.
    public init(replyingOn reply: consuming Sender<InspectionReply>, whileWished wish: consuming Receiver<Bool>) {
        self.reply = reply
        self.wish = wish
    }

    /// A request carries the capabilities of its answer's sender and of the wish.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { request, visit in
            Sender<InspectionReply>.transferWitness.visitSlots(request.reply, visit)
            Receiver<Bool>.transferWitness.visitSlots(request.wish, visit)
        }
    }
}
