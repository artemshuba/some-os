#if SELFTEST_STORAGE_SPACE
    import Churner
    import Drivers
    import Storage
    import Store
    import StoreFormat
    import Support
    import SwiftOS

    /// The proof that a small store goes on for as long as its clients remove or replace what they keep: the
    /// churner commits many times what it holds, round after round, while the storage domain makes room, and an
    /// inspector has all of the store read meanwhile.
    ///
    /// In each round but the last the storage domain's first life faults while it makes room, each time at
    /// another step, and the next goes on. The store takes the whole disk: no scribe writes to it before.
    ///
    /// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
    enum StorageSpaceDemonstration {
        /// The first of the disk's 4 KiB blocks that are the store's: every one is.
        private static let firstBlock = 0

        /// Where the first life faults in each round: as it begins to make room, after some cycles in the middle
        /// of another, and while a client waits. Nil in the last round, which has one life.
        private static var faults: [StorageFault?] {
            [.makingRoom(turn: 1), .makingRoom(turn: 333), .whileAwaited, nil]
        }

        /// The churner's collection that keeps its history.
        private static var ledger: StoreName { "ledger" }

        /// The churner's collection that keeps none.
        private static var scratch: StoreName { "scratch" }

        /// Runs a round for each of ``faults`` over `port`. Returns whether the device is quiet and every page
        /// of theirs came back.
        static func run(over port: VirtioPort, writingTo console: inout Drivers.Console) -> Bool {
            var gaveBack = true

            for fault in faults {
                gaveBack = runRound(over: port, faultingAt: fault, writingTo: &console) && gaveBack
            }

            return gaveBack
        }

        /// Runs a ``StorageRound`` over `port`, whose first life faults at `fault`, with the churner as its
        /// client and the inspector beside it, and writes their lines and their endings. Returns whether the
        /// device is quiet and every page of theirs came back.
        private static func runRound(
            over port: VirtioPort, faultingAt fault: StorageFault?, writingTo console: inout Drivers.Console
        ) -> Bool {
            let churner = TypedDomain(name: Churner.name)
            let ledgers = StoreRight(to: ledger, canWrite: true, heldBy: churner.holder)
            let scratches = StoreRight(to: scratch, canWrite: true, keepsHistory: false, heldBy: churner.holder)
            let inspection = StoreInspection()
            let round = StorageRound(
                over: port, from: firstBlock, mayMakeStore: true, serving: [ledgers, scratches],
                inspectedBy: inspection.right, faultingAt: fault)
            let churnerConsole = round.makeConsole(name: Churner.name)
            let account = PageAccount(pageLimit: Churner.allowancePages)

            churner.start(
                Churner.self,
                granting: ChurnerGrant(
                    console: DomainServices.mintConsole(writingTo: churnerConsole, heldBy: churner.holder),
                    ledgers: ledgers.takeGranted(),
                    scratches: scratches.takeGranted(),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: churner.holder)))

            round.drain(with: [churnerConsole, inspection.start(in: round)], into: &console)
            inspection.writeEnding(to: &console)
            TypedDomainDemonstration.writeEnding(of: churner, to: &console)
            round.writeEndings(to: &console)
            return round.gaveBack && account.pagesInUse == 0
        }
    }
#endif
