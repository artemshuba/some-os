import Author
import Block
import Disk
import Drivers
import Storage
import Store
import StoreFormat
import Support
import SwiftOS

/// The boot's proof that a typed value outlives the boot: three typed domains, each with only the
/// right it needs. The author has the right to one collection, and knows no disk; the storage domain
/// keeps the store in its part of the disk, and has no device; the disk domain drives the device, and
/// knows no store.
///
/// The author commits the next edition of its document, reads it back, drops a transaction and cancels
/// a commit. The host checks the store's image after the boot, and boots again on it
/// (`make test-store`). A disk that keeps nothing is refused: the storage domain says so and ends, and
/// the author finds no store.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum StorageDemonstration {
    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// The first of the disk's 4 KiB blocks that is the store's: the scribe has the first mebibyte.
    /// `Tools/disk-image.py` knows it too.
    private static let firstBlock = 256

    /// How many blocks are the store's: the 3 MiB that are left of the disk's 4.
    private static let blockCount = 768

    /// The author's collection.
    private static let authorsCollection: StoreName = "author"

    /// How many requests the disk's channel holds.
    private static let diskRequestCapacity = 4

    /// How many requests for sessions a client's channel holds.
    private static let storeRequestCapacity = 1

    private static let handOffFailedReason: StaticString = "the kernel could not hand over a right to the store"

    /// The bytes of a kibibyte, in which the arena's line counts.
    private static let kibibyte = 1024

    /// Runs the disk domain over `port`, the storage domain as its client and the author as the storage
    /// domain's, and writes their lines and their endings; returns whether the device is quiet and
    /// every page of theirs came back.
    static func run(over port: VirtioPort, writingTo console: inout Drivers.Console) -> Bool {
        let disk = TypedDomain(name: Disk.name)
        let storage = TypedDomain(name: Storage.name)
        let author = TypedDomain(name: Author.name)
        let diskChannel = ConsoleChannel(name: Disk.name)
        let storageChannel = ConsoleChannel(name: Storage.name, sharingReadinessWith: diskChannel)
        let authorChannel = ConsoleChannel(name: Author.name, sharingReadinessWith: diskChannel)
        let diskAccount = PageAccount(pageLimit: Disk.allowancePages)
        let storageAccount = PageAccount(pageLimit: Storage.allowancePages)
        let authorAccount = PageAccount(pageLimit: Author.allowancePages)

        let blockRequests = DomainServices.makeChannel(
            of: BlockRequest.self, capacity: diskRequestCapacity, senderHeldBy: storage.holder,
            receiverHeldBy: disk.holder)
        let storeRequests = DomainServices.makeChannel(
            of: StoreRequest.self, capacity: storeRequestCapacity, senderHeldBy: .kernel, receiverHeldBy: .kernel)

        disk.start(
            Disk.self,
            granting: DiskGrant(
                console: DomainServices.mintConsole(writingTo: diskChannel, heldBy: disk.holder),
                device: DomainServices.mintVirtio(over: port, heldBy: disk.holder),
                allowance: DomainServices.mintAllowance(over: diskAccount, heldBy: disk.holder),
                requests: blockRequests.second))
        storage.start(
            Storage.self,
            granting: StorageGrant(
                console: DomainServices.mintConsole(writingTo: storageChannel, heldBy: storage.holder),
                disk: blockRequests.first,
                firstBlock: firstBlock,
                blockCount: blockCount,
                allowance: DomainServices.mintAllowance(over: storageAccount, heldBy: storage.holder),
                clients: queued(
                    StoreClient(collection: authorsCollection, canWrite: true, requests: storeRequests.second),
                    for: storage.holder)))
        author.start(
            Author.self,
            granting: AuthorGrant(
                console: DomainServices.mintConsole(writingTo: authorChannel, heldBy: author.holder),
                stores: queued(storeRequests.first, for: author.holder),
                allowance: DomainServices.mintAllowance(over: authorAccount, heldBy: author.holder)))

        // One reader for all three: each waits for the next.
        ConsoleChannel.drain([diskChannel, storageChannel, authorChannel], into: &console, lineStart: lineStart)
        TypedDomainDemonstration.writeEnding(of: author, to: &console)
        TypedDomainDemonstration.writeEnding(of: storage, to: &console)
        TypedDomainDemonstration.writeEnding(of: disk, to: &console)
        writePeak(of: storage, to: &console)

        return port.isQuiet && diskAccount.pagesInUse == 0 && storageAccount.pagesInUse == 0
            && authorAccount.pagesInUse == 0
    }

    /// A channel `holder` receives on, with `message` in it and closed behind it. The capabilities in
    /// `message` must be the kernel's.
    private static func queued<Message: Transferable & ~Copyable>(
        _ message: consuming Message, for holder: SlotHolder
    ) -> Receiver<Message> {
        let channel = DomainServices.makeChannel(
            of: Message.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: holder)
        let sender = channel.first

        guard sender.sendWithoutWaiting(message) else {
            panic(handOffFailedReason)
        }

        return channel.second
    }

    /// Writes the most memory `storage` held at once, of what a domain has.
    private static func writePeak(of storage: TypedDomain, to console: inout Drivers.Console) {
        console.write("SwiftOS: storage: its heap held ")
        console.write(decimal: (storage.peakArenaBytes + kibibyte - 1) / kibibyte)
        console.write(" KiB at most\n")
    }
}
