import Block
import Store
import SwiftOS

/// What the storage domain is started with: its console, the disk and which of its blocks hold the
/// store, its allowance of pages, its clients, and where it faults on purpose, if it does.
public struct StorageGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// Where it asks the disk.
    public let disk: Sender<BlockRequest>

    /// The first of the disk's blocks that are the store's, counted in the store's blocks of 4 KiB.
    public let firstBlock: Int

    /// How many blocks are the store's.
    public let blockCount: Int

    /// The pages it may take.
    public let allowance: PageAllowance

    /// Its clients, every one of them queued before it starts: it takes them until the channel closes,
    /// then serves them until the last lets go.
    public let clients: Receiver<StoreClient>

    /// Where in its first commit it faults on purpose; nil for a life that does not.
    public let fault: StorageFault?

    public init(
        console: consuming Console,
        disk: consuming Sender<BlockRequest>,
        firstBlock: Int,
        blockCount: Int,
        allowance: consuming PageAllowance,
        clients: consuming Receiver<StoreClient>,
        fault: StorageFault?
    ) {
        self.console = console
        self.disk = disk
        self.firstBlock = firstBlock
        self.blockCount = blockCount
        self.allowance = allowance
        self.clients = clients
        self.fault = fault
    }
}
