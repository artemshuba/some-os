import Drivers
import Storage
import Support
import Terminal

/// The disk beside the one the system was loaded from, which may hold a store with programs.
///
/// The kernel never makes a store there: the disk is the user's, and one that holds none is left as it is. Then,
/// and when the disk does not answer, the domains that looked are ended before the shell starts, and the system
/// has no installed programs.
///
/// - Context: Boot thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum DataDisk {
    /// How long the shell waits at most for a disk that does not answer: many times what it takes to open a
    /// store of any size, of which at most 11 blocks are read. The end of the system waits as long for its domains.
    static let limitTicks = 3 * BootTicks.ticksPerSecond

    /// Opens the store on `device`, writes what its domains say to `serial`, and returns what is there, with the
    /// installed programs when it is a store. A machine without the disk has nothing to say.
    static func start(
        _ device: consuming VirtioDomainDevice?, serial: inout Drivers.Console
    ) -> (state: BootInfo.DataDisk, programs: InstalledPrograms?) {
        guard let device else {
            return (.absent, nil)
        }

        guard let port = try? VirtioPort(opening: device) else {
            serial.writeDiagnostic("data disk setup failed\n")
            return (.unusable, nil)
        }

        let programs = InstalledPrograms(over: port)
        let finding = programs.waitForFinding(
            untilTick: InterruptPath.tickCount + limitTicks, writingTo: &serial)

        switch finding {
        case .store(let mebibytes):
            return (.store(mebibytes: mebibytes), programs)

        case .nothing, .unusable:
            programs.stop(within: limitTicks, writingTo: &serial)
            return (finding == .nothing ? .noStore : .unusable, nil)

        case nil:
            // It had its time.
            programs.stop(within: 0, writingTo: &serial)
            return (.timeout, nil)
        }
    }
}
