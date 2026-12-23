import Block
import Storage
import Store
import Support
import someOS

/// What the kernel keeps for the lives of the storage domain, each a domain of its own on a fresh
/// grant: the way to the disk domain, which outlives them, the rights of its clients, which each life
/// serves anew, and each life's console channel and account.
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

    private static let lateLifeReason: StaticString = "a life of the storage domain started after it was let go"

    private static let handOffFailedReason: StaticString = "the kernel could not hand over a client of the store"

    /// The console channels of the expected lives, made at once, so that the boot can drain them
    /// with its other domains' while they run.
    let consoles: [ConsoleChannel]

    /// The console channels of the lives past the expected, which only a fault the boot did not ask
    /// for starts: the boot drains them after the supervisor let the domain go. The last ones alone, so that a
    /// system that runs for long keeps no more for each fault.
    private(set) var extraConsoles: [ConsoleChannel] = []

    /// The account of each life started, in order, but for those whose pages all came back before the next life.
    private(set) var accounts: [PageAccount] = []

    /// What the last life to say so found on the disk, as of the last ``updateFinding()``; nil when every life ended
    /// before. Complete once the supervisor let the domain go.
    private(set) var finding: StorageFinding?

    /// How many lives were started.
    private var startedCount = 0

    /// The first of the disk's 4 KiB blocks that are the store's.
    private let firstBlock: Int

    /// Whether a life may make a store where the disk is marked as new. Each may: the one before may have
    /// ended while it made one.
    private let mayMakeStore: Bool

    /// The rights each life serves.
    private let rights: [StoreRight]

    /// The right to inspect the store that each life serves; nil when nobody has it.
    private let inspection: InspectionRight?

    /// Where each of the first lives faults on purpose, in order. Those after them do not.
    private let faults: [StorageFault]

    /// Where the current life says what it finds.
    private var findings: Receiver<StorageFinding>?

    /// Where the disk domain is asked, until the supervisor lets the domain go.
    private var disk: Sender<BlockRequest>?

    /// The lives of a storage domain that keeps its store from block `firstBlock` on of the disk it asks on
    /// `disk`, or makes it there when `mayMakeStore` is true, each serving `rights` and `inspection`, the
    /// first of which fault at `faults`; their console channels are drained together with `console`.
    init(
        on disk: consuming Sender<BlockRequest>,
        from firstBlock: Int,
        mayMakeStore: Bool,
        serving rights: [StoreRight],
        inspectedBy inspection: InspectionRight?,
        faultingAt faults: [StorageFault],
        drainedWith console: ConsoleChannel
    ) {
        consoles = (0..<Self.expectedCount).map { _ in
            ConsoleChannel(name: Storage.name, sharingReadinessWith: console)
        }
        self.firstBlock = firstBlock
        self.mayMakeStore = mayMakeStore
        self.rights = rights
        self.inspection = inspection
        self.faults = faults
        self.disk = consume disk
    }

    /// The grant of the next life, `domain`: its console, a way to the disk of its own, an allowance on
    /// an account of its own, a client for each right, whose holder gets the other end, and the way to say
    /// what it finds.
    func grant(for domain: TypedDomain) -> StorageGrant {
        startedCount += 1
        let life = startedCount
        accounts.removeAll { $0.pagesInUse == 0 }
        let account = PageAccount(pageLimit: Storage.allowancePages)
        accounts.append(account)

        let findings = DomainServices.makeChannel(
            of: StorageFinding.self, capacity: 1, senderHeldBy: domain.holder, receiverHeldBy: .kernel)
        let current = findings.second
        updateFinding()
        self.findings = consume current

        return StorageGrant(
            console: DomainServices.mintConsole(writingTo: console(of: life), heldBy: domain.holder),
            disk: diskRight(for: domain.holder),
            firstBlock: firstBlock,
            mayMakeStore: mayMakeStore,
            allowance: DomainServices.mintAllowance(over: account, heldBy: domain.holder),
            clients: clients(for: domain.holder),
            inspectors: inspectors(for: domain.holder),
            findings: findings.first,
            fault: life > faults.count ? nil : faults[life - 1])
    }

    /// Ends the lives once the supervisor let the domain go: closes the kernel's way to the disk, so
    /// that the disk domain, with no client left, ends; the channels of rights, so that a client
    /// waiting for another life finds its own closed; and the console channels of the expected lives that
    /// never started, so that the boot stops waiting for their lines.
    func end() {
        updateFinding()
        findings = nil
        disk = nil

        for right in rights {
            right.end()
        }

        inspection?.end()

        for channel in consoles {
            channel.closeUnused()
        }
    }

    /// Keeps what the life under way, or the one that ended, said it found, if it did.
    func updateFinding() {
        if let found = findings?.receiveWithoutWaiting() {
            finding = found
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

    /// A channel `holder` receives on, with a client for each right in it and closed behind them.
    private func clients(for holder: SlotHolder) -> Receiver<StoreClient> {
        let channel = DomainServices.makeChannel(
            of: StoreClient.self, capacity: max(1, rights.count), senderHeldBy: .kernel, receiverHeldBy: holder)
        let sender = channel.first

        for right in rights {
            guard sender.sendWithoutWaiting(right.give()) else {
                panic(Self.handOffFailedReason)
            }
        }

        return channel.second
    }

    /// A channel `holder` receives on, with what the inspector asks on in it, if there is one, and closed behind.
    private func inspectors(for holder: SlotHolder) -> Receiver<Receiver<InspectionRequest>> {
        let channel = DomainServices.makeChannel(
            of: Receiver<InspectionRequest>.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: holder)
        let sender = channel.first

        if let inspection {
            guard sender.sendWithoutWaiting(inspection.give()) else {
                panic(Self.handOffFailedReason)
            }
        }

        return channel.second
    }

    /// The console channel of life `life`: an expected life's, or a new one.
    private func console(of life: Int) -> ConsoleChannel {
        guard life > consoles.count else {
            return consoles[life - 1]
        }

        if extraConsoles.count == Supervisor.keptEndingCount {
            extraConsoles.removeFirst()
        }

        let channel = ConsoleChannel(name: Storage.name)
        extraConsoles.append(channel)
        return channel
    }
}
