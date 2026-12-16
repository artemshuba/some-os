import Arch
import Drivers
import Support
import Synchronization

/// Moves a real domain allocation between the two reads in `ExceptionContext.isActive`.
/// Only the migration test kernel builds this file. The run queue chooses the core each time.
enum ExceptionMigration {
    /// Only observe the display demonstration, where the drivers make many allocations.
    private static let armed = Atomic<Bool>(false)

    /// The domain whose allocation is being checked. Zero leaves the next allocation free to try.
    private static let holder = Atomic<UInt64>(0)

    /// The bit of the core waiting to sample the other core's interrupt.
    private static let observer = Atomic<UInt8>(0)

    /// Set from the other core's interrupt while its exception bit is set.
    private static let peerEntered = Atomic<Bool>(false)

    /// The holder whose next preemption should give another thread a turn.
    private static let yielding = Atomic<UInt64>(0)

    /// The allocation moved to the core whose bit the heap read before the switch.
    private static let migrated = Atomic<Bool>(false)

    /// Two timer periods, long enough for a tick even if the peer has just served one.
    private static let waitTicks: UInt64 = 2

    /// Starts looking for an allocation in a preemptible job.
    static func arm() {
        armed.store(true, ordering: .releasing)
    }

    /// Requires evidence of migration even if the rest of the boot succeeded.
    static func report(to console: inout Drivers.Console) {
        guard migrated.load(ordering: .acquiring) else {
            panic("no allocation resumed on the core whose interrupt it sampled")
        }

        console.writeDiagnostic("heap: allocation continued on the core whose interrupt it sampled\n")
    }

    /// Lets a single allocation wait for a peer interrupt just before the heap checks its context.
    ///
    /// - Context: Thread, in the allocation hook.
    static func beginAllocation() {
        guard armed.load(ordering: .acquiring), OwnCode.isPreemptible,
            holder.compareExchange(expected: 0, desired: Machine.threadHolder, ordering: .acquiringAndReleasing)
                .exchanged
        else {
            return
        }

        let start = Machine.readCounter()
        let limit = Machine.counterFrequency / BootTicks.ticksPerSecond * waitTicks
        peerEntered.store(false, ordering: .relaxed)
        observer.store(Machine.coreIndex.bit, ordering: .releasing)

        while !peerEntered.load(ordering: .acquiring) && Machine.readCounter() &- start < limit {
            Machine.pauseWhileSpinning()
        }

        observer.store(0, ordering: .releasing)
    }

    /// Hands a single slice of QEMU's single-threaded TCG to the waiting core.
    ///
    /// - Context: Interrupt. Never waits for a response.
    static func onInterrupt() {
        let waiting = observer.load(ordering: .acquiring)

        if waiting != 0 && waiting != Machine.coreIndex.bit {
            peerEntered.store(true, ordering: .releasing)
            Machine.pauseWhileSpinning()
        }
    }

    /// Waits for preemption only if the heap actually read the other core's bit. A missed
    /// interrupt or a return on the same core leaves the next allocation free to try.
    ///
    /// - Context: Any. Only the selected domain's own code waits.
    static func afterSnapshot(_ snapshot: UInt8) {
        let selected = holder.load(ordering: .acquiring)
        guard selected != 0, selected == Machine.threadHolder, OwnCode.isPreemptible else {
            return
        }

        defer { holder.store(0, ordering: .releasing) }
        let before = Machine.coreIndex.bit
        guard snapshot != 0, snapshot & before == 0 else {
            return
        }

        yielding.store(selected, ordering: .releasing)
        Machine.waitForInterrupt()
        yielding.store(0, ordering: .releasing)

        let after = Machine.coreIndex.bit
        if before != after && snapshot & after != 0 {
            armed.store(false, ordering: .releasing)
            migrated.store(true, ordering: .releasing)
        }
    }

    /// Gives the original core work so the other core can pick up the preempted job.
    ///
    /// - Context: Thread, under the kernel lock, after returning from the interrupt.
    static func beforeYield() {
        let current = Machine.threadHolder
        guard current != 0,
            yielding.compareExchange(expected: current, desired: 0, ordering: .acquiringAndReleasing).exchanged
        else {
            return
        }

        Scheduler.spawn("peer") {
            KernelLock.waitForInterrupt()
        }
    }
}
