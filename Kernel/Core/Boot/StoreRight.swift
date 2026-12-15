import Store
import StoreFormat
import Support
import SwiftOS

/// A right to one collection of the store, as the kernel gives it: to one domain, again at each life of
/// the storage domain, since the channel that is the right ends with the life that serves it.
///
/// A class: ``StorageLives`` and whoever grants the domain its end share one.
///
/// - Context: Thread, as kernel code.
final class StoreRight {
    /// How many requests for sessions a client's channel holds.
    private static let requestCapacity = 1

    private static let takenTwiceReason: StaticString = "the rights to a collection were granted twice"

    /// The collection.
    private let collection: StoreName

    /// Whether the right is to write it too.
    private let canWrite: Bool

    /// Whether the collection keeps its older revisions.
    private let keepsHistory: Bool

    /// Where the holder gets the right at each life, until the supervisor lets the storage domain go.
    private var holder: Sender<Sender<StoreRequest>>?

    /// The holder's end of that channel, until it is granted.
    private var granted: Receiver<Sender<StoreRequest>>?

    /// The right of `holder` to `collection`, which keeps its history when `keepsHistory` is true, and to
    /// write it too when `canWrite` is.
    init(to collection: StoreName, canWrite: Bool, keepsHistory: Bool = true, heldBy holder: SlotHolder) {
        let stores = DomainServices.makeChannel(
            of: Sender<StoreRequest>.self, capacity: StorageLives.expectedCount, senderHeldBy: .kernel,
            receiverHeldBy: holder)

        let sender = stores.first
        let receiver = stores.second

        self.collection = collection
        self.canWrite = canWrite
        self.keepsHistory = keepsHistory
        self.holder = consume sender
        granted = consume receiver
    }

    /// The holder's end, for its grant, once.
    func takeGranted() -> Receiver<Sender<StoreRequest>> {
        guard let receiver = granted.take() else {
            panic(Self.takenTwiceReason)
        }

        return receiver
    }

    /// Gives the holder the right at a new life of the storage domain, and returns the client that life
    /// is to serve, the kernel's to hand over.
    func give() -> StoreClient {
        let requests = DomainServices.makeChannel(
            of: StoreRequest.self, capacity: Self.requestCapacity, senderHeldBy: .kernel, receiverHeldBy: .kernel)

        // A right the holder never takes closes with the channel, and the life finds its client gone.
        _ = holder?.sendWithoutWaiting(requests.first)

        return StoreClient(
            collection: collection, canWrite: canWrite, keepsHistory: keepsHistory, requests: requests.second)
    }

    /// Closes the channel of rights: a holder that waits for another life finds that none will come.
    func end() {
        holder = nil
    }
}
