import Drivers
import Storage
import Support
import someOS

/// A run of the system's ``StorageDomains`` for a scenario, which writes what both domains say and how they
/// ended.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
final class StorageRound {
    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// The bytes of a kibibyte, in which the arena's line counts.
    private static let kibibyte = 1024

    /// Where the storage domain's first life faults on purpose; nil when it does not.
    private let fault: StorageFault?

    /// Both domains.
    private let domains: StorageDomains

    /// Whether the device is quiet and every page of both domains came back. Asked after
    /// ``writeEndings(to:)``.
    var gaveBack: Bool { domains.gaveBack }

    /// Starts both domains as ``StorageDomains`` does.
    init(
        over port: VirtioPort,
        from firstBlock: Int,
        mayMakeStore: Bool,
        serving rights: [StoreRight],
        inspectedBy inspection: InspectionRight? = nil,
        faultingAt fault: StorageFault?
    ) {
        self.fault = fault
        domains = StorageDomains(
            over: port, from: firstBlock, mayMakeStore: mayMakeStore, serving: rights, inspectedBy: inspection,
            faultingAt: fault.map { [$0] } ?? [])
    }

    /// A console channel for the client `name`, to drain with the round's (``drain(with:into:)``).
    func makeConsole(name: StaticString) -> ConsoleChannel {
        domains.makeConsole(name: name)
    }

    /// Writes the lines of both domains and of `clients` to `console` until all have ended. One reader
    /// for all: each domain waits for the next.
    func drain(with clients: [ConsoleChannel], into console: inout Drivers.Console) {
        ConsoleChannel.drain(
            [domains.diskConsole] + clients + domains.lives.consoles, into: &console, lineStart: Self.lineStart)
    }

    /// Waits until both domains are over, and writes how they ended and what the kernel saw of the
    /// storage domain's lives.
    func writeEndings(to console: inout Drivers.Console) {
        domains.supervisor.join()

        for channel in domains.lives.extraConsoles {
            channel.drain(into: &console, lineStart: Self.lineStart)
        }

        TypedDomainDemonstration.writeEnding(of: domains.disk, to: &console)
        writeLives(to: &console)
    }

    /// Writes how each life of the storage domain ended, whether the first faulted where it was asked to
    /// and the next served to its end, and the most memory the last held at once. A storage domain that
    /// refused its disk had one life, and nothing to fault in.
    private func writeLives(to console: inout Drivers.Console) {
        let endings = domains.supervisor.recentEndings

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
        console.write(decimal: (domains.supervisor.domain.peakArenaBytes + Self.kibibyte - 1) / Self.kibibyte)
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
        case .reading: console.write("for a client that read a large value")
        }
    }
}
