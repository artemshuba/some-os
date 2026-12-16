#if SELFTEST_STORAGE_REPLAY
    import Drivers
    import Replayer
    import Storage
    import Store
    import StoreFormat
    import StoreTrace
    import Support
    import SwiftOS

    /// The proof that the store does in the kernel what its library does on the host: the replayer does the traces
    /// that the library's tests wrote into the store, one in each round, each on four collections of its own.
    ///
    /// In each round the storage domain's first life faults in the middle of the trace, and the next goes on.
    ///
    /// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
    enum StorageReplayDemonstration {
        /// The first of the disk's 4 KiB blocks that are the store's, where the library's tests put it.
        private static let firstBlock = 256

        /// Where the first life faults in each round: at each point of a commit that decides what the next life
        /// finds, far into the trace, and as it makes room.
        private static var faults: [StorageFault] {
            [
                .committing(.superblockQueued, commit: 20), .makingRoom(turn: 100),
                .committing(.beforeFlush, commit: 25), .committing(.beforeAnswer, commit: 15),
            ]
        }

        /// The collection of the traces.
        private static var traces: StoreName { "traces" }

        private static let wrongNameReason: StaticString = "a collection of the replayer has a name that is none"

        private static let handOffFailedReason: StaticString = "the kernel could not hand over the replayer's rights"

        /// Runs a round for each of ``faults`` over `port`. Returns whether the device is quiet and every page
        /// of theirs came back.
        static func run(over port: VirtioPort, writingTo console: inout Drivers.Console) -> Bool {
            var gaveBack = true

            for (number, fault) in faults.enumerated() {
                gaveBack = runRound(number, over: port, faultingAt: fault, writingTo: &console) && gaveBack
            }

            return gaveBack
        }

        /// Runs a ``StorageRound`` over `port`, whose first life faults at `fault`, with the replayer as its client,
        /// which does the trace `number`, and writes their lines and their endings. Returns whether the device is
        /// quiet and every page of theirs came back.
        private static func runRound(
            _ number: Int,
            over port: VirtioPort,
            faultingAt fault: StorageFault,
            writingTo console: inout Drivers.Console
        ) -> Bool {
            let replayer = TypedDomain(name: Replayer.name)
            let readTraces = StoreRight(to: traces, canWrite: false, heldBy: replayer.holder)
            let collections = (0..<TraceModel.collectionCount).map { index in
                StoreRight(
                    to: collection(index, ofTrace: number), canWrite: true,
                    keepsHistory: TraceModel.keepsHistory(index), heldBy: .kernel)
            }
            let round = StorageRound(
                over: port, from: firstBlock, mayMakeStore: false, serving: [readTraces] + collections,
                faultingAt: fault)
            let replayerConsole = round.makeConsole(name: Replayer.name)
            let account = PageAccount(pageLimit: Replayer.allowancePages)

            replayer.start(
                Replayer.self,
                granting: ReplayerGrant(
                    console: DomainServices.mintConsole(writingTo: replayerConsole, heldBy: replayer.holder),
                    traces: readTraces.takeGranted(),
                    number: number,
                    collections: handOver(collections, to: replayer.holder),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: replayer.holder)))

            round.drain(with: [replayerConsole], into: &console)
            TypedDomainDemonstration.writeEnding(of: replayer, to: &console)
            round.writeEndings(to: &console)
            return round.gaveBack && account.pagesInUse == 0
        }

        /// The name of the collection `index` of the trace `number`.
        private static func collection(_ index: Int, ofTrace number: Int) -> StoreName {
            guard let name = StoreName("trace.\(number).\(index)") else {
                panic(wrongNameReason)
            }

            return name
        }

        /// A channel `holder` receives on, with where it gets each of `rights` in it, and closed behind them.
        private static func handOver(
            _ rights: [StoreRight], to holder: SlotHolder
        ) -> Receiver<Receiver<Sender<StoreRequest>>> {
            let channel = DomainServices.makeChannel(
                of: Receiver<Sender<StoreRequest>>.self, capacity: rights.count, senderHeldBy: .kernel,
                receiverHeldBy: holder)
            let sender = channel.first

            for right in rights {
                guard sender.sendWithoutWaiting(right.takeGranted()) else {
                    panic(handOffFailedReason)
                }
            }

            return channel.second
        }
    }
#endif
