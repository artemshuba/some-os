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

    /// Why an attempt ended. Keep the results until all attempts fail so that printing cannot
    /// change the timing of the next one.
    private enum WakeResult {
        case woke
        case peersNotReady
        case differentCore
        case timerAdvanced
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

    /// Attempts allowed for a tick or a competing peer to race the wake signal.
    private static let wakeAttempts = 3

    /// How long the boot thread lends the kernel lock at most, in ticks: another core ticks within
    /// one, and the woken thread runs within one when the signal works, at the next tick when it
    /// does not.
    private static let lendLimitTicks: UInt64 = 2

    private static let spinnersLine: StaticString =
        "domains spinner and twin: ran their own code at once, on two cores\n"
    private static let spinnersMissedLine: StaticString =
        "domains spinner and twin: never seen running their own code at once\n"
    private static let wakeLine: StaticString =
        "cores: a thread made ready while another core idled ran there before its next tick\n"

    /// The domains' lines, which a spinner never writes, would start with this.
    private static let domainLineStart: StaticString = "domain "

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

        console.writeDiagnostic(sawThem ? spinnersLine : spinnersMissedLine)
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
        var peersNotReady = 0
        var differentCore = 0
        var timerAdvanced = 0

        for _ in 0..<wakeAttempts {
            switch wakeResult(onCores: coreCount) {
            case .woke:
                console.writeDiagnostic(wakeLine)
                return
            case .peersNotReady:
                peersNotReady += 1
            case .differentCore:
                differentCore += 1
            case .timerAdvanced:
                timerAdvanced += 1
            }
        }

        console.writeDiagnostic("cores: wake attempts failed, peers not ready ")
        console.write(decimal: peersNotReady)
        console.write(", different core ")
        console.write(decimal: differentCore)
        console.write(", timer advanced ")
        console.write(decimal: timerAdvanced)
        console.write("\n")
    }

    /// Measures the first idle peer in the scheduler's wake order. Its own timer must have
    /// ticked during preparation and must not tick again before the thread runs there.
    ///
    /// The boot thread keeps its own core meanwhile, so the thread can run only on another core.
    /// One that was waiting needs an interrupt to look at the run queue: the signal the scheduler
    /// sends, at once, or else its next tick, which the count shows. A core merely idle is not
    /// enough: one its tick woke while the boot thread held the lock waits for the lock, not for an
    /// interrupt, and would take the thread without any signal.
    private static func wakeResult(onCores coreCount: Int) -> WakeResult {
        // A tick's sleep lets the other cores finish what they ran. The boot thread may wake on
        // another core than it slept on, so its core is read after.
        Scheduler.sleep(ticks: 1)
        let core = Machine.coreIndex
        let peerCount = coreCount - 1

        guard let target = waitForIdleCores(besides: core, count: peerCount) else {
            return .peersNotReady
        }

        // Read the count first. A tick that ends a wait between these reads must either clear
        // the mark or change the count we compare with when the thread runs.
        let ticksBefore = InterruptPath.tickCount(of: target)

        guard waitingCores(besides: core).nonzeroBitCount == peerCount else {
            return .peersNotReady
        }

        let record = WakeRecord()

        let thread = Scheduler.spawn("woken") {
            let ranOn = Machine.coreIndex
            record.ticks.store(InterruptPath.tickCount(of: ranOn), ordering: .relaxed)
            record.core.store(ranOn.rawValue, ordering: .releasing)
        }

        lendKernelLock { record.core.load(ordering: .acquiring) != noCore }
        thread.join()

        guard record.core.load(ordering: .acquiring) == target.rawValue else {
            return .differentCore
        }

        return record.ticks.load(ordering: .relaxed) == ticksBefore ? .woke : .timerAdvanced
    }

    /// Waits for the peer that will receive the signal to tick and for every peer to wait again.
    /// A peer spinning for the lock could take the new thread without any signal.
    private static func waitForIdleCores(besides core: CoreIndex, count: Int) -> CoreIndex? {
        let ticksBefore = PerCore<UInt64> { number in InterruptPath.tickCount(of: CoreIndex(rawValue: number) ?? core) }
        var target: CoreIndex?

        lendKernelLock {
            target = IdleWakeProbe.target(waiting: waitingCores(besides: core), peerCount: count) { peer in
                InterruptPath.tickCount(of: peer) != ticksBefore[peer.rawValue]
            }

            return target != nil
        }

        return target
    }

    /// The mask of other cores in their idle wait, including nonconsecutive core numbers.
    private static func waitingCores(besides core: CoreIndex) -> UInt8 {
        var mask: UInt8 = 0

        for number in 0..<CoreIndex.limit where number != core.rawValue {
            if let other = CoreIndex(rawValue: number), InterruptPath.isWaitingForInterrupt(other) {
                mask |= other.bit
            }
        }

        return mask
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
