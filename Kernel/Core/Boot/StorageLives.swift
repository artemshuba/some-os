import Block
import Storage
import Store
import StoreFormat
import Support
import SwiftOS

/// What the kernel keeps for the lives of the storage domain, each a domain of its own on a fresh
/// grant: the way to the disk domain, which outlives them, the channel on which it gives the author its
/// right at each life, and each life's console channel and account.
///
/// A life's right to the disk is a second sender on the kernel's own, so the disk domain does not find
/// its channel closed between two lives. What a life had queued there stays queued, and is served
/// before anything the next life asks.
///
/// A class: the supervisor's grant maker and the boot thread share one.
///
/// - Context: Thread, as kernel code.
final class StorageLives {
    /// The lives the boot expects: one that faults on purpose in its first commit, and the next.
    static let expectedCount = 2

    /// The first of the disk's 4 KiB blocks that is the store's: the scribe has the first mebibyte.
    /// `Tools/read-store.py` knows it too.
    private static let firstBlock = 256

    /// How many blocks are the store's: the 3 MiB that are left of the disk's 4.
    private static let blockCount = 768

    /// The author's collection.
    private static let authorsCollection: StoreName = "author"

    /// How many requests for sessions a client's channel holds.
    private static let storeRequestCapacity = 1

    private static let lateLifeReason: StaticString = "a life of the storage domain started after it was let go"

    private static let handOffFailedReason: StaticString = "the kernel could not hand over a client of the store"

    /// The console channels of the expected lives, made at once, so that the boot can drain them
    /// with its other domains' while they run.
    let consoles: [ConsoleChannel]

    /// The console channels of the lives past the expected, which only a fault the boot did not ask
    /// for starts: the boot drains them after the supervisor let the domain go.
    private(set) var extraConsoles: [ConsoleChannel] = []

    /// The account of each life started, in order.
    private(set) var accounts: [PageAccount] = []

    /// Where the first life faults on purpose.
    private let fault: StorageFault

    /// Where the disk domain is asked, until the supervisor lets the domain go.
    private var disk: Sender<BlockRequest>?

    /// Where the kernel gives the author its right at each life, until the supervisor lets the domain go.
    private var stores: Sender<Sender<StoreRequest>>?

    /// The lives of a storage domain that asks on `disk`, each serving the author a right it gets on
    /// `stores`, the first of which faults at `fault`; their console channels are drained together with
    /// `console`.
    init(
        on disk: consuming Sender<BlockRequest>,
        givingRightsOn stores: consuming Sender<Sender<StoreRequest>>,
        faultingAt fault: StorageFault,
        drainedWith console: ConsoleChannel
    ) {
        consoles = (0..<Self.expectedCount).map { _ in
            ConsoleChannel(name: Storage.name, sharingReadinessWith: console)
        }
        self.fault = fault
        self.disk = consume disk
        self.stores = consume stores
    }

    /// The grant of the next life, `domain`: its console, a way to the disk of its own, an allowance on
    /// an account of its own, and the author as its one client, whose other end the author gets.
    func grant(for domain: TypedDomain) -> StorageGrant {
        let life = accounts.count + 1
        let account = PageAccount(pageLimit: Storage.allowancePages)
        accounts.append(account)

        let requests = DomainServices.makeChannel(
            of: StoreRequest.self, capacity: Self.storeRequestCapacity, senderHeldBy: .kernel, receiverHeldBy: .kernel)

        // A right the author never takes closes with the channel, and the life finds its client gone.
        _ = stores?.sendWithoutWaiting(requests.first)

        return StorageGrant(
            console: DomainServices.mintConsole(writingTo: console(of: life), heldBy: domain.holder),
            disk: diskRight(for: domain.holder),
            firstBlock: Self.firstBlock,
            blockCount: Self.blockCount,
            allowance: DomainServices.mintAllowance(over: account, heldBy: domain.holder),
            clients: clients(
                StoreClient(collection: Self.authorsCollection, canWrite: true, requests: requests.second),
                for: domain.holder),
            fault: life == 1 ? fault : nil)
    }

    /// Ends the lives once the supervisor let the domain go: closes the kernel's way to the disk, so
    /// that the disk domain, with no client left, ends; the channel of rights, so that the author,
    /// waiting for another life, finds it closed; and the console channels of the expected lives that
    /// never started, so that the boot stops waiting for their lines.
    func end() {
        disk = nil
        stores = nil

        for channel in consoles {
            channel.closeUnused()
        }
    }

    /// A second sender to the disk domain, `holder`'s.
    private func diskRight(for holder: SlotHolder) -> Sender<BlockRequest> {
        switch disk {
        case .some(let disk):
            return DomainServices.duplicate(disk, heldBy: holder)
        case .none:
            panic(Self.lateLifeReason)
        }
    }

    /// A channel `holder` receives on, with `client` in it and closed behind it.
    private func clients(_ client: consuming StoreClient, for holder: SlotHolder) -> Receiver<StoreClient> {
        let channel = DomainServices.makeChannel(
            of: StoreClient.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: holder)
        let sender = channel.first

        guard sender.sendWithoutWaiting(client) else {
            panic(Self.handOffFailedReason)
        }

        return channel.second
    }

    /// The console channel of life `life`: an expected life's, or a new one.
    private func console(of life: Int) -> ConsoleChannel {
        guard life > consoles.count else {
            return consoles[life - 1]
        }

        let channel = ConsoleChannel(name: Storage.name)
        extraConsoles.append(channel)
        return channel
    }
}
