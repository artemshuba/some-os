import StoreFormat
import SwiftOS

/// A client the storage domain serves, as the kernel introduces it: which collection it has the right
/// to, whether it may change it, whether that keeps its history, and where its requests come from.
///
/// The client never names its collection, so it cannot ask for another: whoever holds the other end
/// of `requests` has exactly this right.
public struct StoreClient: ~Copyable, Transferable {
    /// The collection.
    public let collection: StoreName

    /// Whether the client may make new revisions of it.
    public let canWrite: Bool

    /// Whether the collection keeps its older revisions. The first commit makes it so for good: a client
    /// that says otherwise afterwards may read it, and make no revision of it.
    public let keepsHistory: Bool

    /// The client's requests.
    public let requests: Receiver<StoreRequest>

    /// The client that asks on `requests` and has the right to `collection`, which keeps its history when
    /// `keepsHistory` is true, and to write it too when `canWrite` is.
    public init(
        collection: StoreName, canWrite: Bool, keepsHistory: Bool, requests: consuming Receiver<StoreRequest>
    ) {
        self.collection = collection
        self.canWrite = canWrite
        self.keepsHistory = keepsHistory
        self.requests = requests
    }

    /// A client carries the capability of its requests.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { client, visit in
            Receiver<StoreRequest>.transferWitness.visitSlots(client.requests, visit)
        }
    }
}
