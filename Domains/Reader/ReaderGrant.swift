import Store
import SwiftOS

/// What the reader is started with: its console, its right to the author's collection, the snapshots the
/// author sends it, and its allowance of pages.
public struct ReaderGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// Where its right to read the collection comes from: one for each life of the storage domain.
    public let stores: Receiver<Sender<StoreRequest>>

    /// Where the author sends it a snapshot. The channel closes when the author ends.
    public let snapshots: Receiver<Snapshot>

    /// Where it says which revision it read.
    public let readings: Sender<UInt64>

    /// The pages it may take: what it reads into.
    public let allowance: PageAllowance

    public init(
        console: consuming Console,
        stores: consuming Receiver<Sender<StoreRequest>>,
        snapshots: consuming Receiver<Snapshot>,
        readings: consuming Sender<UInt64>,
        allowance: consuming PageAllowance
    ) {
        self.console = console
        self.stores = stores
        self.snapshots = snapshots
        self.readings = readings
        self.allowance = allowance
    }
}
