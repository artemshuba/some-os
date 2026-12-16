#if SELFTEST_LARGE_VALUES
    import Drivers
    import Storage
    import Store
    import StoreFormat
    import Streamer
    import Support
    import SwiftOS

    /// The proof that a value may be larger than any object, and than the memory of all who touch it: the
    /// streamer writes, changes, cuts off and renames films, one commit in each round.
    ///
    /// In each round but one the storage domain's first life faults, and the next goes on. The store takes the
    /// whole disk: no scribe writes to it before.
    ///
    /// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
    enum LargeValuesDemonstration {
        /// The first of the disk's 4 KiB blocks that are the store's: every one is.
        private static let firstBlock = 0

        /// Where the first life faults in each round: as it makes room under a transaction that writes over its
        /// own bytes; in the commit that renames the film, with the new state on its way to the disk, and, for
        /// the next film, before that.
        private static var faults: [StorageFault?] {
            [
                .makingRoom(turn: 20), .committing(.superblockQueued, commit: 1), nil,
                .committing(.beforeSuperblock, commit: 1),
            ]
        }

        /// The streamer's collection.
        private static var collection: StoreName { "films" }

        /// Runs a round for each of ``faults`` over `port`. Returns whether the device is quiet and every page
        /// of theirs came back.
        static func run(over port: VirtioPort, writingTo console: inout Drivers.Console) -> Bool {
            var gaveBack = true

            for fault in faults {
                gaveBack = runRound(over: port, faultingAt: fault, writingTo: &console) && gaveBack
            }

            return gaveBack
        }

        /// Runs a ``StorageRound`` over `port`, whose first life faults at `fault`, with the streamer as its
        /// client, and writes their lines and their endings. Returns whether the device is quiet and every page
        /// of theirs came back.
        private static func runRound(
            over port: VirtioPort, faultingAt fault: StorageFault?, writingTo console: inout Drivers.Console
        ) -> Bool {
            let streamer = TypedDomain(name: Streamer.name)
            let stores = StoreRight(to: collection, canWrite: true, heldBy: streamer.holder)
            let round = StorageRound(
                over: port, from: firstBlock, mayMakeStore: true, serving: [stores], faultingAt: fault)
            let streamerConsole = round.makeConsole(name: Streamer.name)
            let account = PageAccount(pageLimit: Streamer.allowancePages)

            streamer.start(
                Streamer.self,
                granting: StreamerGrant(
                    console: DomainServices.mintConsole(writingTo: streamerConsole, heldBy: streamer.holder),
                    stores: stores.takeGranted(),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: streamer.holder)))

            round.drain(with: [streamerConsole], into: &console)
            TypedDomainDemonstration.writeEnding(of: streamer, to: &console)
            round.writeEndings(to: &console)
            return round.gaveBack && account.pagesInUse == 0
        }
    }
#endif
