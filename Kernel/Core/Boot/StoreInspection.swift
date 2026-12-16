#if SELFTEST_STORAGE_RECOVERY || SELFTEST_STORAGE_SPACE
    import Drivers
    import Inspector
    import Support
    import SwiftOS

    /// The inspector, for a round of the storage domain's: alone with it, or beside its clients.
    ///
    /// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
    final class StoreInspection {
        /// Its right, for the round to serve.
        let right: InspectionRight

        /// The inspector.
        private let inspector = TypedDomain(name: Inspector.name)

        /// An inspector that was not started yet.
        init() {
            right = InspectionRight(heldBy: inspector.holder)
        }

        /// Runs a ``StorageRound`` over `port` whose store starts at the disk's block `firstBlock`, with the
        /// inspector alone: nothing but its scrubs happens to the store. Returns whether the device is quiet and
        /// every page came back.
        static func runAlone(
            over port: VirtioPort, from firstBlock: Int, writingTo console: inout Drivers.Console
        ) -> Bool {
            let inspection = StoreInspection()
            let round = StorageRound(
                over: port, from: firstBlock, mayMakeStore: false, serving: [], inspectedBy: inspection.right,
                faultingAt: nil)
            let channel = inspection.start(in: round)
            round.drain(with: [channel], into: &console)
            inspection.writeEnding(to: &console)
            round.writeEndings(to: &console)
            return round.gaveBack
        }

        /// Starts the inspector in `round`, and returns its console channel, to drain with the round's.
        func start(in round: StorageRound) -> ConsoleChannel {
            let channel = round.makeConsole(name: Inspector.name)

            inspector.start(
                Inspector.self,
                granting: InspectorGrant(
                    console: DomainServices.mintConsole(writingTo: channel, heldBy: inspector.holder),
                    rights: right.takeGranted()))
            return channel
        }

        /// Waits until the inspector is over, and writes how it ended.
        func writeEnding(to console: inout Drivers.Console) {
            TypedDomainDemonstration.writeEnding(of: inspector, to: &console)
        }
    }
#endif
