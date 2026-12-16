import Drivers
import Support

/// The boot's proof that devices that write memory on their own can be driven by typed domains that
/// never name a physical address: the entropy domain (``EntropyDemonstration``), the disk domain
/// with its client and then under the storage domain (``DiskDemonstration``,
/// ``StorageDemonstration``) and the display domain (``DisplayDemonstration``), one after the other.
/// After them, every page frame, buffer, slot and interrupt line of the driver
/// domains has come back.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum DriverDemonstration {
    /// Runs the entropy, the disk and the display demonstrations over `entropy`, `block` and `gpu`,
    /// then writes what the kernel saw of the driver domains' holdings after them.
    static func run(
        entropy: consuming VirtioDomainDevice,
        block: consuming VirtioDomainDevice,
        gpu: consuming VirtioDomainDevice,
        writingTo console: inout Drivers.Console
    ) {
        let openSlotsBefore = DomainRegistry.openSlotCount
        let bufferPagesBefore = KernelHeap.bufferPagesInUse

        let entropyGaveBack = EntropyDemonstration.run(over: entropy, writingTo: &console)
        let diskGaveBack = DiskDemonstration.run(over: block, writingTo: &console)

        #if SELFTEST_EXCEPTION_MIGRATION
            ExceptionMigration.arm()
        #endif

        let displayGaveBack = DisplayDemonstration.run(over: gpu, writingTo: &console)

        #if SELFTEST_EXCEPTION_MIGRATION
            ExceptionMigration.report(to: &console)
        #endif

        let returned =
            entropyGaveBack && diskGaveBack && displayGaveBack && DomainRegistry.everyLineIsAtRest
            && KernelHeap.bufferPagesInUse == bufferPagesBefore && DomainRegistry.openSlotCount == openSlotsBefore

        console.write(
            returned
                ? "SwiftOS: domains under drivers: every page frame, buffer and interrupt line came back\n"
                : "SwiftOS: domains under drivers: a page frame, buffer or interrupt line was not given back\n")
    }
}
