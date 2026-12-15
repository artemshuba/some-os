import Author
import Block
import Disk
import Drivers
import Storage
import Store
import Support
import SwiftOS

/// The boot's proof that a typed value outlives the boot, and the domain that keeps it: three typed
/// domains, each with only the right it needs. The author has the right to one collection, and knows no
/// disk; the storage domain keeps the store in its part of the disk, and has no device; the disk domain
/// drives the device, and knows no store.
///
/// The author commits the next edition of its document. The storage domain's first life faults on
/// purpose in that commit, and the kernel starts the next on a fresh grant, over the same disk domain.
/// The author learns from it whether its commit was done, and repeats it only if not; then it drops a
/// transaction and cancels a commit. The host checks the store's image after the boot, and boots again
/// on it (`make test-store`). A disk that keeps nothing is refused: the storage domain says so and ends,
/// and the author finds no store.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum StorageDemonstration {
    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// How many requests the disk's channel holds.
    private static let diskRequestCapacity = 4

    /// The bytes of a kibibyte, in which the arena's line counts.
    private static let kibibyte = 1024

    #if SELFTEST_STORAGE_FAULTS
        /// Where a kernel built to test the storage domain's end has it fault after the boot's own round,
        /// each in a round of its own: the other points of a commit.
        private static let laterFaults: [StorageFault] = [.beforeFlush, .superblockQueued, .beforeAnswer]
    #endif

    /// Runs a round over `port` whose storage domain faults before its new superblock; a kernel built
    /// with `SELFTEST_STORAGE_FAULTS` then runs one for each of ``laterFaults``. Returns whether the
    /// device is quiet and every page of theirs came back.
    static func run(over port: VirtioPort, writingTo console: inout Drivers.Console) -> Bool {
        var everyGaveBack = runRound(over: port, faultingAt: .beforeSuperblock, writingTo: &console)

        #if SELFTEST_STORAGE_FAULTS
            for fault in laterFaults {
                let gaveBack = runRound(over: port, faultingAt: fault, writingTo: &console)
                everyGaveBack = everyGaveBack && gaveBack
            }
        #endif

        return everyGaveBack
    }

    /// Runs the disk domain over `port`, the supervised storage domain as its client, whose first life
    /// faults at `fault`, and the author as the storage domain's; writes their lines, their endings and
    /// what the kernel saw of the lives. Returns whether the device is quiet and every page of theirs
    /// came back.
    private static func runRound(
        over port: VirtioPort, faultingAt fault: StorageFault, writingTo console: inout Drivers.Console
    ) -> Bool {
        let disk = TypedDomain(name: Disk.name)
        let author = TypedDomain(name: Author.name)
        let diskConsole = ConsoleChannel(name: Disk.name)
        let authorConsole = ConsoleChannel(name: Author.name, sharingReadinessWith: diskConsole)
        let diskAccount = PageAccount(pageLimit: Disk.allowancePages)
        let authorAccount = PageAccount(pageLimit: Author.allowancePages)

        // The kernel keeps a sender of each, for the next life, until the supervisor lets the storage
        // domain go.
        let blockRequests = DomainServices.makeChannel(
            of: BlockRequest.self, capacity: diskRequestCapacity, senderHeldBy: .kernel, receiverHeldBy: disk.holder)
        let stores = DomainServices.makeChannel(
            of: Sender<StoreRequest>.self, capacity: StorageLives.expectedCount, senderHeldBy: .kernel,
            receiverHeldBy: author.holder)
        let lives = StorageLives(
            on: blockRequests.first, givingRightsOn: stores.first, faultingAt: fault, drainedWith: diskConsole)
        let supervisor = Supervisor(TypedDomain(name: Storage.name))
        supervisor.whenLetGo = { lives.end() }

        disk.start(
            Disk.self,
            granting: DiskGrant(
                console: DomainServices.mintConsole(writingTo: diskConsole, heldBy: disk.holder),
                device: DomainServices.mintVirtio(over: port, heldBy: disk.holder),
                allowance: DomainServices.mintAllowance(over: diskAccount, heldBy: disk.holder),
                requests: blockRequests.second))
        supervisor.start(Storage.self, grantingEachLife: lives.grant)
        author.start(
            Author.self,
            granting: AuthorGrant(
                console: DomainServices.mintConsole(writingTo: authorConsole, heldBy: author.holder),
                stores: stores.second,
                allowance: DomainServices.mintAllowance(over: authorAccount, heldBy: author.holder)))

        // One reader for all: each waits for the next.
        ConsoleChannel.drain([diskConsole, authorConsole] + lives.consoles, into: &console, lineStart: lineStart)
        TypedDomainDemonstration.writeEnding(of: author, to: &console)
        supervisor.join()

        for channel in lives.extraConsoles {
            channel.drain(into: &console, lineStart: lineStart)
        }

        TypedDomainDemonstration.writeEnding(of: disk, to: &console)
        writeLives(of: supervisor, lives, faultingAt: fault, to: &console)

        return port.isQuiet && diskAccount.pagesInUse == 0 && authorAccount.pagesInUse == 0
            && lives.accounts.allSatisfy { $0.pagesInUse == 0 }
    }

    /// Writes how each life of the storage domain ended, whether the first faulted at `fault` and the
    /// next served to its end, and the most memory the last held at once. A storage domain that refused
    /// its disk had one life, and no commit to fault in.
    private static func writeLives(
        of supervisor: Supervisor, _ lives: StorageLives, faultingAt fault: StorageFault,
        to console: inout Drivers.Console
    ) {
        let endings = supervisor.recentEndings

        for ending in endings {
            console.write(lineStart)
            console.write(Storage.name)
            console.write(": ")
            ending.write(to: &console)
            console.write("\n")
        }

        if endings.count == StorageLives.expectedCount, endings[0].isFaultInCode, endings[1].isFinish {
            console.write("SwiftOS: storage: its first life faulted ")
            writeMoment(of: fault, to: &console)
            console.write(", and the next opened the store through the same disk domain\n")
        }

        console.write("SwiftOS: storage: its heap held ")
        console.write(decimal: (supervisor.domain.peakArenaBytes + kibibyte - 1) / kibibyte)
        console.write(" KiB at most\n")
    }

    /// Writes where in a commit `fault` is.
    private static func writeMoment(of fault: StorageFault, to console: inout Drivers.Console) {
        switch fault {
        case .beforeFlush: console.write("in a commit, before its first flush")
        case .beforeSuperblock: console.write("in a commit, before its superblock")
        case .superblockQueued: console.write("in a commit, with its superblock on its way")
        case .beforeAnswer: console.write("after a commit, before its answer")
        }
    }
}
