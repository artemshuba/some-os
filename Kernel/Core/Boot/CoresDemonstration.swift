import Arch
import Drivers
import Spinner
import Support
import Synchronization

/// Shows the cores working together, when the machine has more than one: two typed domains run
/// their own code at once on two cores, and a thread made ready while another core idles runs
/// there before that core's next tick.
///
/// - Context: Thread, the boot thread, after every core has joined the scheduler.
enum CoresDemonstration {
    /// What the thread the wake-up step makes ready records: where it ran, and how many ticks that
    /// core had counted when it did.
    private final class WakeRecord: Sendable {
        /// The core the thread ran on, or ``noCore`` until it has run.
        let core = Atomic<Int>(noCore)

        /// That core's tick count when the thread ran.
        let ticks = Atomic<UInt64>(0)
    }

    /// The value of ``WakeRecord/core`` before the thread has run.
    private static let noCore = -1

    /// The second spinner's name; the first is the spinner's own.
    private static let twinName: StaticString = "twin"

    /// Where the two spinners' steps start: different, so they never step in step.
    private static let spinnerSeed: UInt64 = 1
    private static let twinSeed: UInt64 = 2

    /// How many of the boot core's ticks the spinners have to be seen at once: one second.
    private static let atOnceWaitTicks = BootTicks.ticksPerSecond

    /// How many times the wake-up step tries before it says the thread waited. Each try starts just
    /// after another core's tick (``waitForIdleCores(besides:count:)``), so that core's next tick
    /// is nearly a tick away; one may still fall, by chance, before the thread runs.
    private static let wakeAttempts = 3

    /// How long the boot thread lends the kernel lock at most, in ticks: another core ticks within
    /// one, and the woken thread runs within one when the signal works, at the next tick when it
    /// does not.
    private static let lendLimitTicks: UInt64 = 2

    private static let spinnersLine: StaticString =
        "SwiftOS: domains spinner and twin: ran their own code at once, on two cores\n"
    private static let spinnersMissedLine: StaticString =
        "SwiftOS: domains spinner and twin: never seen running their own code at once\n"
    private static let wakeLine: StaticString =
        "SwiftOS: cores: a thread made ready while another core idled ran there before its next tick\n"
    private static let wakeMissedLine: StaticString =
        "SwiftOS: cores: a thread made ready while another core idled waited for that core's tick\n"

    /// The domains' lines, which a spinner never writes, would start with this.
    private static let domainLineStart: StaticString = "SwiftOS: domain "

    /// Runs both steps when `coreCount` cores run, and writes a line for each; with one core, writes
    /// nothing.
    static func run(onCores coreCount: Int, writingTo console: inout Console) {
        guard coreCount > 1 else {
            return
        }

        showSpinnersAtOnce(writingTo: &console)
        showWakeUp(onCores: coreCount, writingTo: &console)
    }

    // MARK: - Two domains at once

    /// Starts two spinners, waits until a tick finds them running their own code at once on two
    /// cores (``InterruptPath/domainsSeenAtOnce``), stops them, and says whether it did.
    private static func showSpinnersAtOnce(writingTo console: inout Console) {
        let spinner = TypedDomain(name: Spinner.name)
        let twin = TypedDomain(name: twinName)
        let channels = [ConsoleChannel(name: Spinner.name), ConsoleChannel(name: twinName)]

        InterruptPath.forgetDomainsSeenAtOnce()
        start(spinner, seed: spinnerSeed, writingTo: channels[0])
        start(twin, seed: twinSeed, writingTo: channels[1])
        let sawThem = waitUntilSeenAtOnce(spinner, twin)

        for domain in [spinner, twin] {
            domain.stop()
            _ = domain.join()
        }

        for channel in channels {
            channel.drain(into: &console, lineStart: domainLineStart)
        }

        console.write(sawThem ? spinnersLine : spinnersMissedLine)
    }

    /// Starts `domain` spinning from `seed`, with a console on `channel`.
    private static func start(_ domain: TypedDomain, seed: UInt64, writingTo channel: ConsoleChannel) {
        domain.start(
            Spinner.self,
            granting: SpinnerGrant(
                console: DomainServices.mintConsole(writingTo: channel, heldBy: domain.holder), seed: seed))
    }

    /// Waits, a tick at a time, until a tick has found `first` and `second` running their own code
    /// at once, for at most ``atOnceWaitTicks``; returns whether one did.
    private static func waitUntilSeenAtOnce(_ first: TypedDomain, _ second: TypedDomain) -> Bool {
        guard let firstWord = OwnCode.holderWord(of: first.holder),
            let secondWord = OwnCode.holderWord(of: second.holder)
        else {
            return false
        }

        for _ in 0..<atOnceWaitTicks {
            Scheduler.sleep(ticks: 1)

            if let (interrupted, other) = InterruptPath.domainsSeenAtOnce,
                (interrupted, other) == (firstWord, secondWord) || (interrupted, other) == (secondWord, firstWord)
            {
                return true
            }
        }

        return false
    }

    // MARK: - Waking an idle core

    /// Makes a thread ready while another core idles, and says whether it ran there before that
    /// core's next tick, in up to ``wakeAttempts`` tries.
    private static func showWakeUp(onCores coreCount: Int, writingTo console: inout Console) {
        for _ in 0..<wakeAttempts where wakesAnIdleCore(onCores: coreCount) {
            console.write(wakeLine)
            return
        }

        console.write(wakeMissedLine)
    }

    /// One try: once another core has ticked and waits for an interrupt again, makes a thread ready
    /// that records where it runs, lends the kernel lock until it has run, and returns whether it ran on a core
    /// that was waiting, with that core's tick count unchanged.
    ///
    /// The boot thread keeps its own core meanwhile, so the thread can run only on another core.
    /// One that was waiting needs an interrupt to look at the run queue: the signal the scheduler
    /// sends, at once, or else its next tick, which the count shows. A core merely idle is not
    /// enough: one its tick woke while the boot thread held the lock waits for the lock, not for an
    /// interrupt, and would take the thread without any signal.
    private static func wakesAnIdleCore(onCores coreCount: Int) -> Bool {
        // A tick's sleep lets the other cores finish what they ran. The boot thread may wake on
        // another core than it slept on, so its core is read after.
        Scheduler.sleep(ticks: 1)
        let core = Machine.coreIndex
        waitForIdleCores(besides: core, count: coreCount - 1)

        // Read the counts first. A tick that ends a wait between these reads must either clear
        // the mark or change the count we compare with when the thread runs.
        let ticksBefore = PerCore<UInt64> { number in InterruptPath.tickCount(of: CoreIndex(rawValue: number) ?? core) }

        guard waitingCoreCount(besides: core) == coreCount - 1 else {
            return false
        }

        let record = WakeRecord()

        let thread = Scheduler.spawn("woken") {
            let ranOn = Machine.coreIndex
            record.ticks.store(InterruptPath.tickCount(of: ranOn), ordering: .relaxed)
            record.core.store(ranOn.rawValue, ordering: .releasing)
        }

        lendKernelLock { record.core.load(ordering: .acquiring) != noCore }
        thread.join()

        let ranOn = record.core.load(ordering: .acquiring)

        guard ranOn != noCore, ranOn != core.rawValue else {
            return false
        }

        return record.ticks.load(ordering: .relaxed) == ticksBefore[ranOn]
    }

    /// Lends the kernel lock until another core has ticked and every other core waits again.
    ///
    /// Any core already spinning for the lock could take the new thread without a wake signal.
    /// Each needs the lock to look at the empty queue and go back to waiting.
    private static func waitForIdleCores(besides core: CoreIndex, count: Int) {
        let ticksBefore = PerCore<UInt64> { number in InterruptPath.tickCount(of: CoreIndex(rawValue: number) ?? core) }

        lendKernelLock {
            for number in 0..<CoreIndex.limit where number != core.rawValue {
                guard let other = CoreIndex(rawValue: number) else {
                    continue
                }

                if InterruptPath.tickCount(of: other) != ticksBefore[number] {
                    return waitingCoreCount(besides: core) == count
                }
            }

            return false
        }
    }

    /// How many other cores are in their idle wait, including cores with nonconsecutive numbers.
    private static func waitingCoreCount(besides core: CoreIndex) -> Int {
        var count = 0

        for number in 0..<CoreIndex.limit where number != core.rawValue {
            if let other = CoreIndex(rawValue: number), InterruptPath.isWaitingForInterrupt(other) {
                count += 1
            }
        }

        return count
    }

    /// Gives the kernel lock up until `isDone` says so, for at most ``lendLimitTicks``, and takes it
    /// back. The boot thread touches nothing of the kernel's meanwhile, `isDone` included, and
    /// keeps its core: kernel code is never preempted.
    ///
    /// The one place a thread runs without the lock outside own code and an idle core's wait: a
    /// demonstration's, so that only another core can run what the lock guards.
    private static func lendKernelLock(until isDone: () -> Bool) {
        let start = Machine.readCounter()
        let limit = Machine.counterFrequency / BootTicks.ticksPerSecond * lendLimitTicks
        KernelLock.release()

        while !isDone() && Machine.readCounter() &- start < limit {
            Machine.pauseWhileSpinning()
        }

        KernelLock.acquire()
    }
}
