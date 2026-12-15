#if SELFTEST_STORAGE_LIMITS
    import Drivers
    import Hoarder
    import StoreFormat
    import Support
    import SwiftOS

    /// The proof that every limit of the store is an error its client gets, and never the storage
    /// domain's end: the hoarder, a client of its own, reaches each, and all of them at once. The kernel's
    /// line about the storage domain's heap then says the most it ever takes.
    ///
    /// The store is as large as one may be, which is the whole disk: no scribe writes to it before.
    ///
    /// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
    enum StorageLimitsDemonstration {
        /// The disk's 4 KiB blocks, every one the store's. `Tools/read-store.py` knows them too.
        private static var blocks: Range<Int> { 0..<1024 }

        /// Runs a ``StorageRound`` over `port` with the hoarder as its client, and writes their lines and
        /// their endings. Returns whether the device is quiet and every page of theirs came back.
        static func run(over port: VirtioPort, writingTo console: inout Drivers.Console) -> Bool {
            let hoarder = TypedDomain(name: Hoarder.name)
            let right = StoreRight(to: "hoard", canWrite: true, heldBy: hoarder.holder)
            let round = StorageRound(over: port, in: blocks, serving: [right], faultingAt: nil)
            let hoarderConsole = round.makeConsole(name: Hoarder.name)
            let account = PageAccount(pageLimit: Hoarder.allowancePages)

            hoarder.start(
                Hoarder.self,
                granting: HoarderGrant(
                    console: DomainServices.mintConsole(writingTo: hoarderConsole, heldBy: hoarder.holder),
                    stores: right.takeGranted(),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: hoarder.holder)))

            round.drain(with: [hoarderConsole], into: &console)
            TypedDomainDemonstration.writeEnding(of: hoarder, to: &console)
            round.writeEndings(to: &console)
            return round.gaveBack && account.pagesInUse == 0
        }
    }
#endif
