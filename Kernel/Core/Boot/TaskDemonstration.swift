import Drivers
import Support
import _Concurrency

/// The boot's proof that Swift concurrency runs on the kernel's executor, in four parts.
///
/// - An actor: ten child tasks increment one actor a hundred times each.
/// - A group: a hundred child tasks sum 1 to 100.
/// - A sleep: a task sleeps three ticks with `KernelClock` and checks the tick count.
/// - A full queue: a spinner task keeps the executor's queue from ever emptying with `Task.yield()`,
///   while a task sleeps with `Task.sleep(for:)` and a kernel thread sleeps with
///   `Scheduler.sleep(ticks:)`; both must wake, which only the executor's yield after a batch lets
///   happen.
///
/// The boot thread starts each part's tasks and waits on an event the part's last task signals. It
/// writes four lines after the threads' lines, which the boot test requires, and panics instead of a
/// line when what it says does not hold.
///
/// - Context: Thread, the boot thread, after `KernelExecutor.start()`.
enum TaskDemonstration {
    /// What the parts' tasks found, and the event each part's last task signals.
    ///
    /// Unchecked: one CPU and a kernel that is not preemptible; the tasks write it on the executor's
    /// thread, a kernel thread writes one flag, and the boot thread reads it only after the event.
    private final class Findings: @unchecked Sendable {
        var counted = 0
        var groupSum = 0
        var sleptTicks: UInt64 = 0
        var sleepCancelled = false
        var threadSleeperWoke = false
        var taskSleeperWoke = false
        var spinnerGaveUp = false

        /// Signalled by the last task of each part.
        let partDone = Event()
    }

    /// An actor with one counter, so each increment is a hop onto its executor.
    private actor Counter {
        var value = 0

        func increment() {
            value += 1
        }
    }

    /// How many child tasks increment the actor, and how many times each does.
    private static let incrementingTaskCount = 10
    private static let incrementsPerTask = 100

    /// The number the group sums up to, from 1.
    private static let groupLimit = 100

    /// How long the sleeping task sleeps, in ticks.
    private static let sleepTicks: UInt64 = 3

    /// How long the full-queue part's sleepers sleep: the kernel thread in ticks, the task by
    /// `Duration`, three ticks' worth.
    private static let threadSleepTicks: UInt64 = 2
    private static let taskSleep = Duration.milliseconds(30)

    /// How many turns the spinner takes before it gives up on the sleepers: far more than three
    /// ticks of turns, so only a broken executor reaches it.
    private static let spinnerTurnLimit = 1_000_000

    /// The start of every line the demonstration writes.
    ///
    /// Part of the boot-test interface: the boot test requires the four lines whole,
    /// `TASK_ACTOR_LINE`, `TASK_GROUP_LINE`, `TASK_SLEEP_LINE` and `TASK_QUEUE_LINE` in the
    /// Makefile. Change them with this text and with the lines' words below.
    private static let lineStart: StaticString = "SwiftOS: tasks: "

    private static let countReason: StaticString = "the actor counted wrong"
    private static let sumReason: StaticString = "the task group summed wrong"
    private static let earlyWakeReason: StaticString = "a sleeping task woke early"
    private static let starvedReason: StaticString = "the sleepers never woke while the queue stayed full"

    /// Runs the four parts and writes their lines.
    static func run(writingTo console: inout Console) {
        let findings = Findings()
        countOnAnActor(findings, writingTo: &console)
        sumInAGroup(findings, writingTo: &console)
        sleep(findings, writingTo: &console)
        wakeWhileTheQueueIsFull(findings, writingTo: &console)
    }

    /// Ten child tasks increment one actor: one line.
    private static func countOnAnActor(_ findings: Findings, writingTo console: inout Console) {
        let counter = Counter()

        Task {
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<incrementingTaskCount {
                    group.addTask {
                        for _ in 0..<incrementsPerTask {
                            await counter.increment()
                        }
                    }
                }
            }

            findings.counted = await counter.value
            findings.partDone.signal()
        }

        findings.partDone.wait()

        guard findings.counted == incrementingTaskCount * incrementsPerTask else {
            panic(countReason)
        }

        console.write(lineStart)
        console.write("actor counted ")
        console.write(decimal: UInt64(findings.counted))
        console.write("\n")
    }

    /// A hundred child tasks sum 1 to 100: one line.
    private static func sumInAGroup(_ findings: Findings, writingTo console: inout Console) {
        Task {
            findings.groupSum = await withTaskGroup(of: Int.self) { group in
                for number in 1...groupLimit {
                    group.addTask { number }
                }

                var total = 0
                for await part in group {
                    total += part
                }

                return total
            }

            findings.partDone.signal()
        }

        findings.partDone.wait()

        guard findings.groupSum == groupLimit * (groupLimit + 1) / 2 else {
            panic(sumReason)
        }

        console.write(lineStart)
        console.write("group sum ")
        console.write(decimal: UInt64(findings.groupSum))
        console.write("\n")
    }

    /// A task sleeps three ticks: one line.
    private static func sleep(_ findings: Findings, writingTo console: inout Console) {
        Task {
            let start = InterruptPath.tickCount

            do {
                try await KernelClock.sleep(ticks: sleepTicks)
            } catch {
                findings.sleepCancelled = true
            }

            findings.sleptTicks = InterruptPath.tickCount - start
            findings.partDone.signal()
        }

        findings.partDone.wait()

        guard !findings.sleepCancelled, findings.sleptTicks >= sleepTicks else {
            panic(earlyWakeReason)
        }

        console.write(lineStart)
        console.write("slept ")
        console.write(decimal: sleepTicks)
        console.write(" ticks\n")
    }

    /// A spinner keeps the queue full while a task and a thread sleep: one line.
    private static func wakeWhileTheQueueIsFull(_ findings: Findings, writingTo console: inout Console) {
        let sleeper = Scheduler.spawn("sleeper") {
            Scheduler.sleep(ticks: threadSleepTicks)
            findings.threadSleeperWoke = true
        }

        Task {
            do {
                try await Task.sleep(for: taskSleep)
                findings.taskSleeperWoke = true
            } catch {
                findings.sleepCancelled = true
            }
        }

        Task {
            await spin(until: findings)
            findings.partDone.signal()
        }

        findings.partDone.wait()
        sleeper.join()

        guard !findings.spinnerGaveUp, !findings.sleepCancelled else {
            panic(starvedReason)
        }

        console.write(lineStart)
        console.write("a sleeper woke while the queue stayed full\n")
    }

    /// Yields until both sleepers have woken, or gives up after ``spinnerTurnLimit`` turns.
    private static func spin(until findings: Findings) async {
        var turns = 0

        while !(findings.threadSleeperWoke && findings.taskSleeperWoke) {
            guard turns < spinnerTurnLimit else {
                findings.spinnerGaveUp = true
                return
            }

            await Task.yield()
            turns += 1
        }
    }
}
