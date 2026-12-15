#if SELFTEST_STORAGE_LIMITS
    import Drivers
    import Hoarder
    import Store
    import StoreFormat
    import Support
    import SwiftOS

    /// The proof that every limit of the store is an error its client gets, and never the storage
    /// domain's end: the hoarder, a client of its own, reaches each, and all of them at once. The kernel's
    /// line about the storage domain's heap then says the most it takes.
    ///
    /// The store takes the whole disk: no scribe writes to it before. The disk is marked as new, and first a
    /// storage domain that may make no store is given it, which must leave it as it is.
    ///
    /// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
    enum StorageLimitsDemonstration {
        /// The first of the disk's 4 KiB blocks that are the store's: every one is.
        private static let firstBlock = 0

        /// The hoarder's collections.
        private static var collections: [StoreName] { ["hoard", "hoard 2", "hoard 3", "hoard 4"] }

        /// Runs a round that may make no store, and then the hoarder's, over `port`. Returns whether the
        /// device is quiet and every page of theirs came back.
        static func run(over port: VirtioPort, writingTo console: inout Drivers.Console) -> Bool {
            let untrusted = StorageRound(
                over: port, from: firstBlock, mayMakeStore: false, serving: [], faultingAt: nil)
            untrusted.drain(with: [], into: &console)
            untrusted.writeEndings(to: &console)

            let gaveBack = runHoarder(over: port, writingTo: &console)
            return untrusted.gaveBack && gaveBack
        }

        /// Runs a ``StorageRound`` over `port` with the hoarder as its client, and writes their lines and
        /// their endings. Returns whether the device is quiet and every page of theirs came back.
        private static func runHoarder(over port: VirtioPort, writingTo console: inout Drivers.Console) -> Bool {
            let hoarder = TypedDomain(name: Hoarder.name)
            let rights = collections.map { StoreRight(to: $0, canWrite: true, heldBy: hoarder.holder) }
            let contrary = StoreRight(
                to: collections[0], canWrite: true, keepsHistory: false, heldBy: hoarder.holder)
            let round = StorageRound(
                over: port, from: firstBlock, mayMakeStore: true, serving: rights + [contrary], faultingAt: nil)
            let hoarderConsole = round.makeConsole(name: Hoarder.name)
            let account = PageAccount(pageLimit: Hoarder.allowancePages)

            hoarder.start(
                Hoarder.self,
                granting: HoarderGrant(
                    console: DomainServices.mintConsole(writingTo: hoarderConsole, heldBy: hoarder.holder),
                    stores: InlineArray { rights[$0].takeGranted() },
                    contraryStores: contrary.takeGranted(),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: hoarder.holder)))

            round.drain(with: [hoarderConsole], into: &console)
            TypedDomainDemonstration.writeEnding(of: hoarder, to: &console)
            round.writeEndings(to: &console)
            return round.gaveBack && account.pagesInUse == 0
        }
    }
#endif
