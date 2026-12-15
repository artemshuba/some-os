import Store
import SwiftOS

/// What the author is started with: its console, its rights to two collections, the reader it shows a
/// snapshot to, and its allowance of pages.
public struct AuthorGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// Where its right to write the collection comes from: one for each life of the storage domain.
    public let stores: Receiver<Sender<StoreRequest>>

    /// Where its right to write its diary comes from, as ``stores``.
    public let diaries: Receiver<Sender<StoreRequest>>

    /// Where it sends a snapshot for another domain to read.
    public let snapshots: Sender<Snapshot>

    /// Where the other domain says which revision it read.
    public let readings: Receiver<UInt64>

    /// The pages it may take: what it reads into and writes from.
    public let allowance: PageAllowance

    public init(
        console: consuming Console,
        stores: consuming Receiver<Sender<StoreRequest>>,
        diaries: consuming Receiver<Sender<StoreRequest>>,
        snapshots: consuming Sender<Snapshot>,
        readings: consuming Receiver<UInt64>,
        allowance: consuming PageAllowance
    ) {
        self.console = console
        self.stores = stores
        self.diaries = diaries
        self.snapshots = snapshots
        self.readings = readings
        self.allowance = allowance
    }
}
