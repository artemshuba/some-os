import someOS

/// A question to the programs domain, with the only sender of a channel for its one answer. A session that lost
/// interest drops the receiver, and an image on its way goes back to where its pages came from.
public struct ProgramRequest: ~Copyable, Transferable {
    /// What is asked.
    public let query: ProgramQuery

    /// Where the answer goes.
    public let reply: Sender<ProgramReply>

    public init(_ query: ProgramQuery, replyingOn reply: consuming Sender<ProgramReply>) {
        self.query = query
        self.reply = reply
    }

    /// A request carries the capability of its answer's sender.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { request, visit in
            Sender<ProgramReply>.transferWitness.visitSlots(request.reply, visit)
        }
    }
}
