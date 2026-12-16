import Client
import Counter
import Drivers
import Faulter
import Spinner
import Support
import someOS

/// The boot's proof that a typed domain can be preempted, stopped and restarted.
///
/// Four domains run under supervisors at once:
///
/// - the spinner never awaits; ticks preempt it, so the others run beside it, and its supervisor
///   stops it after a few ticks;
/// - the counter fails a run-time check on one request; its supervisor starts it again with the
///   same receiver, and the next life serves the requests that come;
/// - the client asks the counter ten times; the answer the counter died serving never comes, its
///   channel closes, and the client asks again;
/// - the crasher faults on every start, and its supervisor gives up past its budget.
///
/// Then the open capabilities and the thread stacks are as they were before them.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum SupervisionDemonstration {
    /// The spinner under its supervisor, with what it would write on, and how many jobs typed
    /// domains had run when it started.
    private struct Spinning {
        let supervisor: Supervisor
        let channel: ConsoleChannel
        let jobsRunBefore: Int
    }

    /// The counter and the client under their supervisors, with what the client writes on.
    private struct Asking {
        let counter: Supervisor
        let client: Supervisor
        let channel: ConsoleChannel
    }

    /// How many ticks the spinner spins before its supervisor stops it.
    private static let spinTicks: UInt64 = 5

    /// How many numbers the client asks the counter about.
    private static let askedCount = 10

    /// The code the counter fails on: one of the client's numbers.
    private static let failingCode = 5

    /// How many requests the counter's channel holds.
    private static let requestCapacity = 1

    /// Where the spinner's steps start.
    private static let spinnerSeed: UInt64 = 1

    /// The crasher's name.
    private static let crasherName: StaticString = "crasher"

    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// The line written once the supervised domains have given everything back.
    ///
    /// Part of the boot-test interface: the boot test requires `DOMAIN_SUPERVISED_LINE` in the
    /// Makefile.
    private static let returnedLine: StaticString =
        "domains under supervision: every capability and thread stack came back\n"

    private static let keptReason: StaticString = "supervised typed domains kept capabilities or thread stacks"

    /// Runs the four, and writes their lines.
    static func run(writingTo console: inout Drivers.Console) {
        let openSlotsBefore = DomainRegistry.openSlotCount
        let stacksBefore = KernelHeap.threadStacksInUse

        let spinning = startSpinner()
        let asking = startCounterAndClient()
        let crasher = startCrasher()

        Scheduler.sleep(ticks: spinTicks)
        stopSpinner(spinning, writingTo: &console)
        asking.channel.drain(into: &console, lineStart: lineStart)

        for supervisor in [asking.counter, asking.client, crasher] {
            supervisor.join()
            writeLives(of: supervisor, to: &console)
        }

        guard DomainRegistry.openSlotCount == openSlotsBefore, KernelHeap.threadStacksInUse == stacksBefore else {
            panic(keptReason)
        }

        console.writeDiagnostic(returnedLine)
    }

    // MARK: - Starting

    /// Starts the spinner under a supervisor.
    private static func startSpinner() -> Spinning {
        let supervisor = Supervisor(TypedDomain(name: Spinner.name))
        let channel = ConsoleChannel(name: Spinner.name)
        let spinning = Spinning(supervisor: supervisor, channel: channel, jobsRunBefore: DomainRegistry.jobsRun)

        supervisor.start(
            Spinner.self,
            granting: SpinnerGrant(
                console: DomainServices.mintConsole(writingTo: channel, heldBy: supervisor.domain.holder),
                seed: spinnerSeed))
        return spinning
    }

    /// Starts the counter and the client under supervisors, the client's sender reaching the
    /// counter's receiver.
    private static func startCounterAndClient() -> Asking {
        let counter = Supervisor(TypedDomain(name: Counter.name))
        let client = Supervisor(TypedDomain(name: Client.name))
        let channel = ConsoleChannel(name: Client.name)
        let requests = DomainServices.makeChannel(
            of: Pair<Int, Sender<Int>>.self, capacity: requestCapacity, senderHeldBy: client.domain.holder,
            receiverHeldBy: counter.domain.holder)

        counter.start(Counter.self, granting: CounterGrant(requests: requests.second, failingCode: failingCode))
        client.start(
            Client.self,
            granting: ClientGrant(
                console: DomainServices.mintConsole(writingTo: channel, heldBy: client.domain.holder),
                requests: requests.first, count: askedCount))
        return Asking(counter: counter, client: client, channel: channel)
    }

    /// Starts the crasher under a supervisor: a faulter that overflows on every start.
    private static func startCrasher() -> Supervisor {
        let crasher = Supervisor(TypedDomain(name: crasherName))
        crasher.start(Faulter.self, granting: FaulterGrant(fault: .overflow, number: Int.max, peer: nil))
        return crasher
    }

    // MARK: - Stopping

    /// Stops the spinner through its supervisor, and writes how it ended and whether other domains
    /// ran jobs while it spun.
    private static func stopSpinner(_ spinning: Spinning, writingTo console: inout Drivers.Console) {
        let supervisor = spinning.supervisor
        supervisor.stop()
        supervisor.join()

        let jobsBeside = DomainRegistry.jobsRun - spinning.jobsRunBefore - supervisor.domain.jobCount
        spinning.channel.drain(into: &console, lineStart: lineStart)
        writeLives(of: supervisor, to: &console)

        writeLineStart(of: supervisor, to: &console)
        console.write(
            jobsBeside > 0
                ? "spun without awaiting for ticks, while other domains ran their jobs beside it\n"
                : "spun alone\n")
    }

    // MARK: - Lines

    /// Writes a line for each life of `supervisor`'s domain it kept, numbered from 1 by all its lives,
    /// and one more when the supervisor gave up.
    private static func writeLives(of supervisor: Supervisor, to console: inout Drivers.Console) {
        var life = supervisor.endedLifeCount - supervisor.recentEndings.count

        for ending in supervisor.recentEndings {
            life += 1
            writeLineStart(of: supervisor, to: &console)
            console.write("life ")
            console.write(decimal: life)
            console.write(" ")
            ending.write(to: &console)
            console.write("\n")
        }

        guard supervisor.gaveUp else {
            return
        }

        writeLineStart(of: supervisor, to: &console)
        console.write("its supervisor gave up after ")
        console.write(decimal: Supervisor.restartLimit)
        console.write(" restarts in ")
        console.write(decimal: Supervisor.restartWindowTicks)
        console.write(" ticks\n")
    }

    /// Writes the start of a line about `supervisor`'s domain, up to its name, a colon and a space.
    private static func writeLineStart(of supervisor: Supervisor, to console: inout Drivers.Console) {
        console.writeDiagnostic(lineStart)
        console.write(supervisor.domain.name)
        console.write(": ")
    }
}
