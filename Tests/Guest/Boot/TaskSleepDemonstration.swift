import Arch
import Drivers
import Support
import _Concurrency

/// The boot's proof that a task sleeps as long as it asks, and no longer once cancelled, in three
/// parts.
///
/// - Ticks: a task sleeps three ticks with `KernelClock` and checks the tick count.
/// - A duration: a task sleeps 10 ms with `Task.sleep(for:)` from three points of a tick, just
///   after it, in the middle and late, and measures each sleep on the system counter. None may be
///   shorter: a sleep counted in ticks would be, from a late point, since the tick under way is
///   mostly over.
/// - Cancellation: a task cancelled before it starts, and forty tasks cancelled together while they
///   sleep for an hour, all end with `CancellationError`, and the clock keeps none of them filed.
///
/// The boot thread starts each part's task and waits on an event the task signals. It writes three
/// lines among the tasks' lines, which the boot test requires, and panics instead of a line when
/// what it says does not hold.
///
/// - Context: Thread, the boot thread, after `KernelExecutor.start()`.
enum TaskSleepDemonstration {
    /// What the parts' tasks found, and the event each part's task signals.
    ///
    /// Unchecked: the kernel lock serializes all access. The tasks write it on the executor's
    /// thread, and the boot thread reads it only after the event.
    private final class Findings: @unchecked Sendable {
        var sleptTicks: UInt64 = 0
        var shortestSleep = UInt64.max
        var cancelledCount = 0
        var sleptWrongly = false

        /// Signalled by each part's task when it is done.
        let partDone = Event()
    }

    /// How many ticks the first part's task sleeps.
    private static let sleepTicks: UInt64 = 3

    /// How long the second part's task sleeps each time, in milliseconds: one tick at 100 Hz, so a
    /// sleep counted in ticks from a late point would end after a fraction of it.
    private static let sleepMilliseconds: Int64 = 10

    /// Milliseconds in a second.
    private static let millisecondsPerSecond: UInt64 = 1000

    /// Where in a tick each of the second part's sleeps starts, in tenths of the tick: just after it,
    /// in the middle, and late.
    private static let startingTenths: [UInt64] = [0, 5, 9]

    /// Tenths in a tick.
    private static let tenthsPerTick: UInt64 = 10

    /// How many tasks the third part cancels together while they sleep.
    private static let cancelledGroupSize = 40

    /// How long the cancelled tasks would sleep: an hour, so nothing but cancellation ends it within
    /// a boot.
    private static let cancelledSleep = Duration.seconds(3600)

    /// The start of every line the demonstration writes.
    ///
    /// Part of the boot-test interface: the boot test requires the three lines whole,
    /// `TASK_SLEEP_LINE`, `TASK_DURATION_LINE` and `TASK_CANCEL_LINE` in mk/boot-lines.mk. Change them
    /// with this text and with the lines' words below.
    private static let lineStart: StaticString = "tasks: "

    private static let earlyWakeReason: StaticString = "a sleeping task woke early"
    private static let shortSleepReason: StaticString = "a task's sleep ended early"
    private static let cancellationReason: StaticString = "a cancelled sleep did not end as cancelled"

    /// Runs the three parts and writes their lines.
    static func run(writingTo console: inout Console) {
        let findings = Findings()
        sleepTicks(findings, writingTo: &console)
        sleepFromThreePointsOfATick(findings, writingTo: &console)
        cancelSleepers(findings, writingTo: &console)
    }

    /// A task sleeps three ticks: one line.
    private static func sleepTicks(_ findings: Findings, writingTo console: inout Console) {
        Task {
            let start = InterruptPath.tickCount

            do {
                try await KernelClock.sleep(ticks: sleepTicks)
            } catch {
                findings.sleptWrongly = true
            }

            findings.sleptTicks = InterruptPath.tickCount - start
            findings.partDone.signal()
        }

        findings.partDone.wait()

        guard !findings.sleptWrongly, findings.sleptTicks >= sleepTicks else {
            panic(earlyWakeReason)
        }

        console.writeDiagnostic(lineStart)
        console.write("slept ")
        console.write(decimal: sleepTicks)
        console.write(" ticks\n")
    }

    /// A task sleeps 10 ms from three points of a tick, each measured on the counter: one line.
    private static func sleepFromThreePointsOfATick(_ findings: Findings, writingTo console: inout Console) {
        Task {
            for tenths in startingTenths {
                startLate(byTenthsOfATick: tenths)
                let start = Machine.readCounter()

                do {
                    try await Task.sleep(for: .milliseconds(sleepMilliseconds))
                } catch {
                    findings.sleptWrongly = true
                }

                findings.shortestSleep = min(findings.shortestSleep, Machine.readCounter() - start)
            }

            findings.partDone.signal()
        }

        findings.partDone.wait()

        let requestedCounts = Machine.counterFrequency * UInt64(sleepMilliseconds) / millisecondsPerSecond

        guard !findings.sleptWrongly, findings.shortestSleep >= requestedCounts else {
            panic(shortSleepReason)
        }

        console.writeDiagnostic(lineStart)
        console.write("slept ")
        console.write(decimal: UInt64(sleepMilliseconds))
        console.write(" ms from three points of a tick\n")
    }

    /// One task cancelled before it starts, then forty cancelled while they sleep: one line.
    private static func cancelSleepers(_ findings: Findings, writingTo console: inout Console) {
        Task {
            let early = Task { await sleepUntilCancelled() }
            early.cancel()
            let earlyCancelled = await early.value

            let groupCancelled = await withTaskGroup(of: Bool.self) { group in
                for _ in 0..<cancelledGroupSize {
                    group.addTask { await sleepUntilCancelled() }
                }

                // The children's first jobs are queued before this task's next one, so each has
                // filed its sleep by the time the group is cancelled.
                await Task.yield()
                group.cancelAll()

                var count = 0

                for await cancelled in group where cancelled {
                    count += 1
                }

                return count
            }

            findings.cancelledCount = (earlyCancelled ? 1 : 0) + groupCancelled
            findings.partDone.signal()
        }

        findings.partDone.wait()

        guard findings.cancelledCount == cancelledGroupSize + 1, KernelClock.sleeperCount == 0 else {
            panic(cancellationReason)
        }

        console.writeDiagnostic(lineStart)
        console.write("cancelled ")
        console.write(decimal: UInt64(findings.cancelledCount))
        console.write(" sleepers\n")
    }

    /// Sleeps for an hour; returns whether the sleep ended by cancellation.
    private static func sleepUntilCancelled() async -> Bool {
        do {
            try await Task.sleep(for: cancelledSleep)
            return false
        } catch {
            return true
        }
    }

    /// Spins until the next tick, then for `tenths` tenths of a tick more. It holds the executor's
    /// thread, and so every task and thread, for up to two ticks: a demonstration may.
    private static func startLate(byTenthsOfATick tenths: UInt64) {
        let tick = InterruptPath.tickCount

        while InterruptPath.tickCount == tick {}

        let tickSeen = Machine.readCounter()
        let lateness = Machine.counterFrequency / BootTicks.ticksPerSecond * tenths / tenthsPerTick

        while Machine.readCounter() - tickSeen < lateness {}
    }
}
