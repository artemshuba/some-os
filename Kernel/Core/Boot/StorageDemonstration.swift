import Author
import Drivers
import Reader
import Storage
import Store
import StoreFormat
import Support
import SwiftOS

/// The boot's proof that a typed value outlives the boot, and the domain that keeps it, and that a
/// client reaches what its right says and nothing else: four typed domains, each with only the right it
/// needs. The author may write two collections, its document's and its diary, and knows no disk; the
/// reader may read the first; the storage domain keeps the store in its part of the disk, and has no
/// device; the disk domain drives the device, and knows no store.
///
/// The author commits the next edition of its document. The storage domain's first life faults on
/// purpose in that commit, and the kernel starts the next on a fresh grant, over the same disk domain.
/// The author learns from it whether its commit was done, and repeats it only if not. It drops a
/// transaction, is refused its diary through the other collection, and sends the reader a snapshot. The
/// reader reads the document by its own right and through that snapshot, and is refused a change and the
/// diary. Then the author commits once more, and ends; the reader's snapshots show what they did.
///
/// The host checks the store's image after the boot, and boots again on it (`make test-store`). A disk
/// that holds no store and is not marked as new is refused, as is one that cannot keep a store: the
/// storage domain says so and ends, and the author finds no store (`make test-unfit-disks`).
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum StorageDemonstration {
    /// The first of the disk's 4 KiB blocks that are the store's: the scribe has the first mebibyte, and the
    /// store the rest, however large the disk is. `Tools/disk-image.py` and `Tools/read-store.py` know it too.
    private static let firstBlock = 256

    /// The collection of the author's document, which the reader may read.
    private static var documents: StoreName { "author" }

    /// The author's own collection, which no other domain has a right to, and which keeps no history.
    private static var diary: StoreName { "diary" }

    /// How many snapshots, and how many answers, wait between the author and the reader.
    private static let handOverCapacity = 1

    #if SELFTEST_STORAGE_FAULTS
        /// Where a kernel built to test the storage domain's end has it fault after the boot's own round,
        /// each in a round of its own: the other points of its first commit.
        private static let laterPoints: [CommitPoint] = [.beforeFlush, .superblockQueued, .beforeAnswer]
    #endif

    /// Runs a round over `port` whose storage domain faults before its new superblock; a kernel built
    /// with `SELFTEST_STORAGE_FAULTS` then runs one for each of ``laterPoints``, and one built with
    /// `SELFTEST_STORAGE_RECOVERY` has the store inspected before and meanwhile (``StoreInspection``). Returns
    /// whether the device is quiet and every page of theirs came back.
    static func run(over port: VirtioPort, writingTo console: inout Drivers.Console) -> Bool {
        #if SELFTEST_STORAGE_RECOVERY
            let inspectionGaveBack = StoreInspection.runAlone(over: port, from: firstBlock, writingTo: &console)
        #else
            let inspectionGaveBack = true
        #endif

        var everyGaveBack = runRound(over: port, faultingAt: .beforeSuperblock, writingTo: &console)

        #if SELFTEST_STORAGE_FAULTS
            for point in laterPoints {
                let gaveBack = runRound(over: port, faultingAt: point, writingTo: &console)
                everyGaveBack = everyGaveBack && gaveBack
            }
        #endif

        return everyGaveBack && inspectionGaveBack
    }

    /// Runs a ``StorageRound`` over `port`, whose storage domain faults in its first commit at `point`, with the
    /// author and the reader as its clients; writes their lines and their endings. Returns whether the device is
    /// quiet and every page of theirs came back.
    private static func runRound(
        over port: VirtioPort, faultingAt point: CommitPoint, writingTo console: inout Drivers.Console
    ) -> Bool {
        let author = TypedDomain(name: Author.name)
        let reader = TypedDomain(name: Reader.name)
        let writeDocuments = StoreRight(to: documents, canWrite: true, heldBy: author.holder)
        let writeDiary = StoreRight(to: diary, canWrite: true, keepsHistory: false, heldBy: author.holder)
        let readDocuments = StoreRight(to: documents, canWrite: false, heldBy: reader.holder)

        #if SELFTEST_STORAGE_RECOVERY
            let inspection = StoreInspection()
            let inspectionRight: InspectionRight? = inspection.right
        #else
            let inspectionRight: InspectionRight? = nil
        #endif

        let round = StorageRound(
            over: port, from: firstBlock, mayMakeStore: true, serving: [writeDocuments, writeDiary, readDocuments],
            inspectedBy: inspectionRight, faultingAt: .committing(point, commit: 1))
        let authorConsole = round.makeConsole(name: Author.name)
        let readerConsole = round.makeConsole(name: Reader.name)
        let authorAccount = PageAccount(pageLimit: Author.allowancePages)
        let readerAccount = PageAccount(pageLimit: Reader.allowancePages)

        // The author sends a snapshot, and the reader says when it has read it.
        let snapshots = DomainServices.makeChannel(
            of: Snapshot.self, capacity: handOverCapacity, senderHeldBy: author.holder, receiverHeldBy: reader.holder)
        let readings = DomainServices.makeChannel(
            of: UInt64.self, capacity: handOverCapacity, senderHeldBy: reader.holder, receiverHeldBy: author.holder)

        author.start(
            Author.self,
            granting: AuthorGrant(
                console: DomainServices.mintConsole(writingTo: authorConsole, heldBy: author.holder),
                stores: writeDocuments.takeGranted(),
                diaries: writeDiary.takeGranted(),
                snapshots: snapshots.first,
                readings: readings.second,
                allowance: DomainServices.mintAllowance(over: authorAccount, heldBy: author.holder)))
        reader.start(
            Reader.self,
            granting: ReaderGrant(
                console: DomainServices.mintConsole(writingTo: readerConsole, heldBy: reader.holder),
                stores: readDocuments.takeGranted(),
                snapshots: snapshots.second,
                readings: readings.first,
                allowance: DomainServices.mintAllowance(over: readerAccount, heldBy: reader.holder)))

        #if SELFTEST_STORAGE_RECOVERY
            round.drain(with: [authorConsole, readerConsole, inspection.start(in: round)], into: &console)
            inspection.writeEnding(to: &console)
        #else
            round.drain(with: [authorConsole, readerConsole], into: &console)
        #endif

        TypedDomainDemonstration.writeEnding(of: author, to: &console)
        TypedDomainDemonstration.writeEnding(of: reader, to: &console)
        round.writeEndings(to: &console)

        return round.gaveBack && authorAccount.pagesInUse == 0 && readerAccount.pagesInUse == 0
    }
}
