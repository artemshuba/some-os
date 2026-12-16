import Arch
import Drivers
import Support

/// Starts every other core the device tree describes, and waits until each ticks on its own timer.
///
/// A started core enters a thread of its own (``Scheduler/makeCoreThread(for:running:)``), turns on
/// its half of the interrupt path, takes the kernel lock and joins the scheduler, whose thread
/// becomes its idle thread: from then on it runs whichever thread is ready, and the domains' own
/// code without the lock.
enum CoreStartup {
    /// The start of the line that says how many cores run.
    private static let lineStart: StaticString = "cpus: "

    /// The rest of that line.
    private static let lineEnd: StaticString = " started, each ticking on its own timer\n"

    /// How many ticks of its own each started core must count before the boot goes on: enough to
    /// show its timer runs, its interrupts come and its handler returns.
    private static let ticksRequired: UInt64 = 3

    /// How many of the boot core's ticks it waits for the others to count theirs: one second.
    private static let tickWaitLimit = BootTicks.ticksPerSecond

    /// Why the boot stops when a started core has not counted its ticks in time.
    private static let silentCoreReason: StaticString = "a started core did not tick"

    /// Starts the other cores, waits for their ticks, writes how many cores run and returns it.
    ///
    /// - Context: Thread, on the boot core, after the interrupt path has started.
    static func run(writingTo console: inout Console) -> Int {
        let started = startOtherCores()
        waitForTicks(of: started)

        let coreCount = started.count + 1
        console.writeDiagnostic(lineStart)
        console.write(decimal: UInt64(coreCount))
        console.write(lineEnd)
        return coreCount
    }

    /// Starts each core of the device tree other than the calling one, and returns their numbers.
    ///
    /// A core the kernel does not number (``Arch/Machine/coreIndex(ofAffinity:)``) is left out.
    private static func startOtherCores() -> [CoreIndex] {
        let bootAffinity = Machine.coreAffinity
        var cores = readDeviceTree().cores
        var started: [CoreIndex] = []

        while let affinity = cores.next() {
            guard affinity != bootAffinity, let core = Machine.coreIndex(ofAffinity: affinity) else {
                continue
            }

            let context = Scheduler.makeCoreThread(for: core) { CoreStartup.runStartedCore() }

            do {
                try Machine.startCore(affinity: affinity, on: context)
            } catch {
                panic(error.reason)
            }

            started.append(core)
        }

        return started
    }

    /// Waits until each of `cores` has counted ``ticksRequired`` ticks, for at most
    /// ``tickWaitLimit`` of the boot core's. It waits without the kernel lock, which the started
    /// cores take to join the scheduler.
    private static func waitForTicks(of cores: [CoreIndex]) {
        let deadline = InterruptPath.tickCount + tickWaitLimit

        while !cores.allSatisfy({ InterruptPath.tickCount(of: $0) >= ticksRequired }) {
            guard InterruptPath.tickCount < deadline else {
                panic(silentCoreReason)
            }

            KernelLock.waitForInterrupt()
        }
    }

    /// The first code a started core runs in Swift, in its thread, with interrupts masked: turns on
    /// its half of the interrupt path, which unmasks them, takes the kernel lock and joins the
    /// scheduler for good.
    private static func runStartedCore() {
        InterruptPath.startThisCore()

        #if SELFTEST_CORE_FAULT
            // A read near address zero on the started core: the core-fault test requires its fault
            // line, which names core 1, from the core's own fault stack.
            Machine.faultOnPurpose(.readNull)
        #endif

        KernelLock.acquire()
        Scheduler.joinThisCore()
    }
}
