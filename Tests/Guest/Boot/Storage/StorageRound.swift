import Block
import Disk
import Drivers
import Storage
import Support
import someOS

/// The disk domain over a port and the supervised storage domain as its client, started together, for
/// the domains that hold rights to the store.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
final class StorageRound {
    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// How many requests the disk's channel holds.
    private static let diskRequestCapacity = 4

    /// The bytes of a kibibyte, in which the arena's line counts.
    private static let kibibyte = 1024

    /// The device's port.
    private let port: VirtioPort

    /// Where the storage domain's first life faults on purpose; nil when it does not.
    private let fault: StorageFault?

    /// The disk domain.
    private let disk = TypedDomain(name: Disk.name)

    /// The disk domain's console channel, whose readiness the others share.
    private let diskConsole = ConsoleChannel(name: Disk.name)

    /// The disk domain's account.
    private let diskAccount = PageAccount(pageLimit: Disk.allowancePages)

    /// What outlives each life of the storage domain.
    private let lives: StorageLives

    /// What starts them.
    private let supervisor = Supervisor(TypedDomain(name: Storage.name))

    /// Whether the device is quiet and every page of both domains came back. Asked after
    /// ``writeEndings(to:)``.
    var gaveBack: Bool {
        port.isQuiet && diskAccount.pagesInUse == 0 && lives.accounts.allSatisfy { $0.pagesInUse == 0 }
    }

    /// Starts the disk domain over `port` and the storage domain, which keeps its store from the disk's
    /// block `firstBlock` on, or makes it there when `mayMakeStore` is true, and serves `rights` and `inspection`,
    /// and whose first life faults at `fault`, when that is given.
    init(
        over port: VirtioPort,
        from firstBlock: Int,
        mayMakeStore: Bool,
        serving rights: [StoreRight],
        inspectedBy inspection: InspectionRight? = nil,
        faultingAt fault: StorageFault?
    ) {
        self.port = port
        self.fault = fault

        // The kernel keeps a sender, for the next life, until the supervisor lets the storage domain go.
        let blockRequests = DomainServices.makeChannel(
            of: BlockRequest.self, capacity: Self.diskRequestCapacity, senderHeldBy: .kernel,
            receiverHeldBy: disk.holder)
        let lives = StorageLives(
            on: blockRequests.first, from: firstBlock, mayMakeStore: mayMakeStore, serving: rights,
            inspectedBy: inspection, faultingAt: fault, drainedWith: diskConsole)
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

    /// A console channel for the client `name`, to drain with the round's (``drain(with:into:)``).
    func makeConsole(name: StaticString) -> ConsoleChannel {
        ConsoleChannel(name: name, sharingReadinessWith: diskConsole)
    }

    /// Writes the lines of both domains and of `clients` to `console` until all have ended. One reader
    /// for all: each domain waits for the next.
    func drain(with clients: [ConsoleChannel], into console: inout Drivers.Console) {
        ConsoleChannel.drain([diskConsole] + clients + lives.consoles, into: &console, lineStart: Self.lineStart)
    }

    /// Waits until both domains are over, and writes how they ended and what the kernel saw of the
    /// storage domain's lives.
    func writeEndings(to console: inout Drivers.Console) {
        supervisor.join()

        for channel in lives.extraConsoles {
            channel.drain(into: &console, lineStart: Self.lineStart)
        }

        TypedDomainDemonstration.writeEnding(of: disk, to: &console)
        writeLives(to: &console)
    }

    /// Writes how each life of the storage domain ended, whether the first faulted where it was asked to
    /// and the next served to its end, and the most memory the last held at once. A storage domain that
    /// refused its disk had one life, and nothing to fault in.
    private func writeLives(to console: inout Drivers.Console) {
        let endings = supervisor.recentEndings

        for ending in endings {
            console.writeDiagnostic(Self.lineStart)
            console.write(Storage.name)
            console.write(": ")
            ending.write(to: &console)
            console.write("\n")
        }

        if let fault, endings.count == StorageLives.expectedCount, endings[0].isFaultInCode, endings[1].isFinish {
            console.writeDiagnostic("storage: its first life faulted ")
            Self.writeMoment(of: fault, to: &console)
            console.write(", and the next opened the store through the same disk domain\n")
        }

        console.writeDiagnostic("storage: its heap held ")
        console.write(decimal: (supervisor.domain.peakArenaBytes + Self.kibibyte - 1) / Self.kibibyte)
        console.write(" KiB at most\n")
    }

    /// Writes where `fault` is.
    private static func writeMoment(of fault: StorageFault, to console: inout Drivers.Console) {
        switch fault {
        case .committing(let point, let commit):
            console.write(point == .beforeAnswer ? "after " : "in ")

            if commit > 1 {
                console.write("commit ")
                console.write(decimal: commit)
            } else {
                console.write("a commit")
            }

            switch point {
            case .beforeFlush: console.write(", before its first flush")
            case .beforeSuperblock: console.write(", before its superblock")
            case .superblockQueued: console.write(", with its superblock on its way")
            case .beforeAnswer: console.write(", before its answer")
            }
        case .makingRoom(let turn):
            console.write("at step ")
            console.write(decimal: turn)
            console.write(" of making room")
        case .whileAwaited: console.write("making room that a client waited for")
        }
    }
}
