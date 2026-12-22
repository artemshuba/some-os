import Block
import Store
import someOS

/// What the storage domain is started with: its console, the disk, where on it the store starts and whether
/// it may be made, its allowance of pages, its clients and inspectors, where it says what it found, and where it
/// faults on purpose, if it does.
public struct StorageGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// Where it asks the disk.
    public let disk: Sender<BlockRequest>

    /// The first of the disk's blocks that are the store's, counted in the store's blocks of 4 KiB. All that
    /// follow are: the disk says how many there are.
    public let firstBlock: Int

    /// Whether a store may be made where the disk bears the mark of a new one. The kernel says so of the
    /// images its own build makes; on any other disk a mark gives nobody leave to write.
    public let mayMakeStore: Bool

    /// The pages it may take.
    public let allowance: PageAllowance

    /// Its clients, every one of them queued before it starts: it takes them until the channel closes,
    /// then serves them until the last lets go.
    public let clients: Receiver<StoreClient>

    /// The rights to have the whole store read and checked, queued as the clients are. None comes with a client's
    /// right, and none gives one.
    public let inspectors: Receiver<Receiver<InspectionRequest>>

    /// Where it says what it found on the disk, once, before it serves anybody and after its line about it: whoever
    /// hears of the store can show the line.
    public let findings: Sender<StorageFinding>

    /// Where in its first commit, or in making room, it faults on purpose; nil for a life that does not.
    public let fault: StorageFault?

    public init(
        console: consuming Console,
        disk: consuming Sender<BlockRequest>,
        firstBlock: Int,
        mayMakeStore: Bool,
        allowance: consuming PageAllowance,
        clients: consuming Receiver<StoreClient>,
        inspectors: consuming Receiver<Receiver<InspectionRequest>>,
        findings: consuming Sender<StorageFinding>,
        fault: StorageFault?
    ) {
        self.console = console
        self.disk = disk
        self.firstBlock = firstBlock
        self.mayMakeStore = mayMakeStore
        self.allowance = allowance
        self.clients = clients
        self.inspectors = inspectors
        self.findings = findings
        self.fault = fault
    }
}
