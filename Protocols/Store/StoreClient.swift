import StoreFormat
import SwiftOS

/// A client the storage domain serves, as the kernel introduces it: which collection it has the right
/// to, whether it may change it, and where its requests come from.
///
/// The client never names its collection, so it cannot ask for another: whoever holds the other end
/// of `requests` has exactly this right.
public struct StoreClient: ~Copyable, Transferable {
    /// The collection.
    public let collection: StoreName

    /// Whether the client may make new revisions of it.
    public let canWrite: Bool

    /// The client's requests.
    public let requests: Receiver<StoreRequest>

    /// The client that asks on `requests` and has the right to `collection`, to write it too when
    /// `canWrite` is true.
    public init(collection: StoreName, canWrite: Bool, requests: consuming Receiver<StoreRequest>) {
        self.collection = collection
        self.canWrite = canWrite
        self.requests = requests
    }

    /// A client carries the capability of its requests.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { client, visit in
            Receiver<StoreRequest>.transferWitness.visitSlots(client.requests, visit)
        }
    }
}
