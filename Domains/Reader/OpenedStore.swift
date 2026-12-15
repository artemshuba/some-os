import Store
import SwiftOS

/// The reader's right to the author's collection, at the life of the storage domain that serves it now.
struct OpenedStore: ~Copyable {
    /// The right.
    let store: Store

    /// The same right, to ask on without the protocol's API (``HandmadeSession``).
    let requests: Sender<StoreRequest>

    /// The revision that was the newest when it was opened.
    let snapshot: Snapshot
}
