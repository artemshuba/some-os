import Drivers
import Support
import Terminal

/// The disk beside the one the system was loaded from, which may hold a store.
///
/// The kernel never makes a store there: the disk is the user's, and one that holds none is left as it is.
/// Nobody holds a right to the store yet, so the storage domain opens it, says what it found and ends with
/// the disk domain, before the shell starts.
///
/// - Context: Boot thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum DataDisk {
    /// The store takes the whole disk.
    private static let firstBlock = 0

    /// How long the shell waits at most for a disk that does not answer: many times what it takes to open a
    /// store of any size, of which at most 11 blocks are read.
    private static let limitTicks = 3 * BootTicks.ticksPerSecond

    /// The start of every line about one typed domain, as in the direct profile.
    private static let lineStart: StaticString = "domain "

    /// Opens the store on `device`, writes what both domains say to `serial`, and returns what is there. A
    /// machine without the disk has nothing to say.
    static func inspect(
        _ device: consuming VirtioDomainDevice?, serial: inout Drivers.Console
    ) -> BootInfo.DataDisk {
        guard let device else {
            return .absent
        }

        guard let port = try? VirtioPort(opening: device) else {
            serial.writeDiagnostic("data disk setup failed\n")
            return .unusable
        }

        let domains = StorageDomains(over: port, from: firstBlock, mayMakeStore: false, serving: [])
        let hasEnded = ConsoleChannel.drain(
            domains.consoles, into: &serial, lineStart: lineStart, untilTick: InterruptPath.tickCount + limitTicks)

        if !hasEnded {
            domains.stop()
            serial.writeDiagnostic("data disk timeout\n")
            ConsoleChannel.drain(domains.consoles, into: &serial, lineStart: lineStart)
        }

        domains.join()

        for channel in domains.lives.extraConsoles {
            channel.drain(into: &serial, lineStart: lineStart)
        }

        guard hasEnded else {
            return .timeout
        }

        return switch domains.lives.finding {
        case .store(let mebibytes): .store(mebibytes: mebibytes)
        case .nothing: .noStore
        case .unusable, nil: .unusable
        }
    }
}
