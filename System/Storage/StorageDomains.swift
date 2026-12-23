import Block
import Disk
import Storage
import Support
import someOS

/// The disk domain over a port and the supervised storage domain as its client, started together, for
/// the domains that hold rights to the store.
///
/// The one setup of both: the interactive profile's data disk and every storage scenario of the direct
/// profile start it.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
final class StorageDomains {
    /// How many requests the disk's channel holds.
    private static let diskRequestCapacity = 4

    /// The disk domain.
    let disk = TypedDomain(name: Disk.name)

    /// What starts the storage domain's lives.
    let supervisor = Supervisor(TypedDomain(name: Storage.name))

    /// What outlives each life of the storage domain.
    let lives: StorageLives

    /// The disk domain's console channel, whose readiness the others share.
    let diskConsole = ConsoleChannel(name: Disk.name)

    /// The device's port.
    private let port: VirtioPort

    /// The disk domain's account.
    private let diskAccount = PageAccount(pageLimit: Disk.allowancePages)

    /// The console channels of both domains, to drain together: the disk's and the storage domain's expected
    /// lives'.
    var consoles: [ConsoleChannel] { [diskConsole] + lives.consoles }

    /// Whether the device is quiet and every page of both domains came back. Asked after ``join()``.
    var gaveBack: Bool {
        port.isQuiet && diskAccount.pagesInUse == 0 && lives.accounts.allSatisfy { $0.pagesInUse == 0 }
    }

    /// Starts the disk domain over `port` and the storage domain, which keeps its store from the disk's
    /// block `firstBlock` on, or makes it there when `mayMakeStore` is true, and serves `rights` and `inspection`,
    /// and whose first lives fault at `faults`, one after the other.
    init(
        over port: VirtioPort,
        from firstBlock: Int,
        mayMakeStore: Bool,
        serving rights: [StoreRight],
        inspectedBy inspection: InspectionRight? = nil,
        faultingAt faults: [StorageFault] = []
    ) {
        self.port = port

        // The kernel keeps a sender, for the next life, until the supervisor lets the storage domain go.
        let blockRequests = DomainServices.makeChannel(
            of: BlockRequest.self, capacity: Self.diskRequestCapacity, senderHeldBy: .kernel,
            receiverHeldBy: disk.holder)
        let lives = StorageLives(
            on: blockRequests.first, from: firstBlock, mayMakeStore: mayMakeStore, serving: rights,
            inspectedBy: inspection, faultingAt: faults, drainedWith: diskConsole)
        self.lives = lives
        supervisor.whenLetGo = { lives.end() }

        disk.start(
            Disk.self,
            granting: DiskGrant(
                console: DomainServices.mintConsole(writingTo: diskConsole, heldBy: disk.holder),
                device: DomainServices.mintVirtio(over: port, heldBy: disk.holder),
                allowance: DomainServices.mintAllowance(over: diskAccount, heldBy: disk.holder),
                requests: blockRequests.second))
        supervisor.start(Storage.self, grantingEachLife: lives.grant)
    }

    /// A console channel for the client `name`, to drain with both domains' (``consoles``).
    func makeConsole(name: StaticString) -> ConsoleChannel {
        ConsoleChannel(name: name, sharingReadinessWith: diskConsole)
    }

    /// Asks both domains to stop, whatever they wait for. The storage domain gets no other life.
    func stop() {
        supervisor.stop()
        disk.stop()
    }

    /// Waits until both domains are over.
    func join() {
        supervisor.join()
        _ = disk.join()
    }
}
