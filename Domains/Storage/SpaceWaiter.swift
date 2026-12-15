import Store
import SwiftOS

/// A client that waits for room, for the storage domain to answer when it is done making some.
///
/// A class, as ``ServedClient``. It takes no task: its request waits in a list, and the service goes on with
/// the client's others. Dropping it closes the client's channel, which is how it hears that the domain ended.
final class SpaceWaiter: Sendable {
    /// What it asked.
    private let request: StoreRequest

    /// How many blocks have to be free for it; nil when it came without a ticket, which is no request.
    let neededBlockCount: Int?

    /// The client that asked `request`. Its transaction is still open when `isWriting` is true, and what that
    /// stored is there; otherwise the client has to store it again.
    init(_ request: consuming StoreRequest, isWriting: Bool) {
        // The client may have written any numbers into it.
        neededBlockCount = request.ticket.map { ticket in
            let whole = ticket.neededBlockCount.addingReportingOverflow(isWriting ? 0 : ticket.storedBlockCount)
            return whole.overflow ? .max : whole.partialValue
        }

        self.request = request
    }

    /// Answers with `result`. A client that gave up waiting does not hear it.
    func answer(_ result: StoreResult) async {
        try? await request.reply.send(StoreReply(refusing: result))
    }
}
