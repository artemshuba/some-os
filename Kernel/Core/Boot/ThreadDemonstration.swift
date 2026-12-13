import Arch
import Drivers
import Support

/// The boot's proof that the kernel runs threads, in four parts.
///
/// - Turns: two threads take turns writing to a shared log, each giving way after every entry,
///   while the boot thread gives way until both have finished; then their stacks are back.
/// - Sleep: the boot thread sleeps five ticks, while only the idle thread is left to run.
/// - An event and a join: a producer hands three numbers to a consumer, sleeping a tick before
///   each and signalling an event after; the consumer waits on the event whenever it has nothing
///   to take; the boot thread joins both, and checks that the consumer's body, which held an
///   object, let it go though the boot thread still holds the consumer.
/// - Registers: two threads each fill the registers a call must keep with values of their own, then
///   yield to the other, several times; the values must come back, which only a switch that saves
///   and restores them gives.
///
/// It writes six lines after the heap's lines, which the boot test requires, and panics instead of
/// a line when what it says does not hold.
///
/// - Context: Thread, after `Scheduler.start()`.
enum ThreadDemonstration {
    /// One entry of the shared log: which thread wrote it, in which of its rounds.
    private struct Entry {
        /// The name of the thread that wrote it.
        let writer: StaticString

        /// The round, from 1.
        let round: Int
    }

    /// The log both threads write: a class, so the two threads' bodies share one.
    private final class Log {
        /// What was written, in order.
        var entries: [Entry] = []
    }

    /// What the producer and the consumer share: the numbers handed over and not yet taken, the
    /// ones taken, and the event that says a number is there.
    private final class Handover {
        /// Numbers the producer put down, oldest first.
        var waiting: [Int] = []

        /// Numbers the consumer took, in order.
        var taken: [Int] = []

        /// Signalled after each number is put down.
        let numberReady = Event()

        /// Whether the object the consumer's body held was released.
        var consumerBodyReleased = false
    }

    /// How many times the register part's threads found a register changed across a switch.
    private final class RegisterTally {
        var lost = 0
    }

    /// An object a thread's body holds, which says on the handover when it is released.
    private final class Captive {
        let handover: Handover

        init(reportingTo handover: Handover) {
            self.handover = handover
        }

        deinit {
            handover.consumerBodyReleased = true
        }
    }

    /// How many rounds each thread writes, and how many numbers the producer hands over.
    private static let roundCount = 3

    /// How long the boot thread sleeps, in ticks.
    private static let sleepTicks: UInt64 = 5

    /// The start of every line the demonstration writes.
    ///
    /// Part of the boot-test interface: the boot test requires the six lines whole,
    /// `THREAD_ORDER_LINE`, `THREAD_END_LINE`, `THREAD_SLEEP_LINE`, `THREAD_EVENT_LINE`,
    /// `THREAD_JOIN_LINE` and `THREAD_REGISTER_LINE` in the Makefile. Change them with this text and with the lines' words
    /// below.
    private static let lineStart: StaticString = "SwiftOS: threads: "

    private static let stacksKeptReason: StaticString = "finished threads kept their stacks"
    private static let earlyWakeReason: StaticString = "a sleeping thread woke early"
    private static let handoverReason: StaticString = "the consumer took the wrong numbers"
    private static let joinReason: StaticString = "a joined thread had not finished"
    private static let bodyKeptReason: StaticString = "a finished thread kept its body"
    private static let registerReason: StaticString = "a switch lost a callee-saved register"

    /// Runs the demonstration and writes its six lines.
    static func run(writingTo console: inout Console) {
        takeTurns(writingTo: &console)
        sleep(writingTo: &console)
        handOver(writingTo: &console)
        keepRegisters(writingTo: &console)
    }

    #if SELFTEST_THREAD_OVERFLOW
        /// Overflows a thread's stack on purpose: a thread recurses without end in slot 2 of the
        /// region, the first free once the idle thread holds slot 0 and the executor's thread slot 1.
        /// The thread-overflow test requires the panic of an overflow of a thread's stack, with an
        /// address in slot 2's guard.
        static func overflowAThreadStack() -> Never {
            Scheduler.spawn("descender") { _ = descend(from: 0) }

            while true {
                Scheduler.yield()
            }
        }

        /// Calls itself with no end the compiler can see, and does work after each call, so the
        /// recursion is neither a loop nor a tail call: every level takes a frame.
        @inline(never)
        private static func descend(from depth: UInt64) -> UInt64 {
            if depth == .max {
                return 0
            }

            let below = descend(from: depth + 1)
            return below ^ (below >> 1) ^ depth
        }
    #endif

    /// Two threads take turns, and their stacks come back: two lines.
    private static func takeTurns(writingTo console: inout Console) {
        let stacksBefore = KernelHeap.threadStacksInUse
        let log = Log()
        let ping = Scheduler.spawn("ping") { play("ping", into: log) }
        let pong = Scheduler.spawn("pong") { play("pong", into: log) }

        while ping.state != .finished || pong.state != .finished {
            Scheduler.yield()
        }

        writeOrder(of: log, to: &console)

        guard KernelHeap.threadStacksInUse == stacksBefore else {
            panic(stacksKeptReason)
        }

        console.write(lineStart)
        console.write("both finished, stacks returned\n")
    }

    /// The boot thread sleeps, and checks it slept long enough: one line.
    private static func sleep(writingTo console: inout Console) {
        let start = InterruptPath.tickCount
        Scheduler.sleep(ticks: sleepTicks)

        guard InterruptPath.tickCount - start >= sleepTicks else {
            panic(earlyWakeReason)
        }

        console.write(lineStart)
        console.write("slept ")
        console.write(decimal: sleepTicks)
        console.write(" ticks, woke at tick ")
        console.write(decimal: sleepTicks)
        console.write(" or later\n")
    }

    /// A producer hands numbers to a consumer through an event, and the boot thread joins both:
    /// two lines.
    private static func handOver(writingTo console: inout Console) {
        let handover = Handover()
        let consumer = spawnConsumer(of: handover)
        let producer = Scheduler.spawn("producer") { produce(into: handover) }
        consumer.join()
        producer.join()

        guard handover.taken == Array(1...roundCount) else {
            panic(handoverReason)
        }

        console.write(lineStart)
        console.write("consumer took ")
        writeList(handover.taken, to: &console)
        console.write(" from the producer\n")

        guard consumer.state == .finished, producer.state == .finished else {
            panic(joinReason)
        }

        guard handover.consumerBodyReleased else {
            panic(bodyKeptReason)
        }

        console.write(lineStart)
        console.write("joined\n")
    }

    /// Two threads check the registers a call must keep across switches to each other: one line.
    private static func keepRegisters(writingTo console: inout Console) {
        let tally = RegisterTally()
        let first = Scheduler.spawn("registers 1") { checkRegisters(into: tally) }
        let second = Scheduler.spawn("registers 2") { checkRegisters(into: tally) }
        first.join()
        second.join()

        guard tally.lost == 0 else {
            panic(registerReason)
        }

        console.write(lineStart)
        console.write("callee-saved registers survived the switch\n")
    }

    /// Fills the registers a call must keep and yields, ``roundCount`` times, counting each time
    /// they came back changed.
    private static func checkRegisters(into tally: RegisterTally) {
        for _ in 1...roundCount where !Machine.calleeSavedRegistersSurvive({ Scheduler.yield() }) {
            tally.lost += 1
        }
    }

    /// The consumer, whose body holds a ``Captive``: the closure is its only owner, so it goes when
    /// the scheduler lets the body go.
    private static func spawnConsumer(of handover: Handover) -> KernelThread {
        let captive = Captive(reportingTo: handover)

        return Scheduler.spawn("consumer") {
            withExtendedLifetime(captive) {
                consume(from: handover)
            }
        }
    }

    /// Puts down 1 to ``roundCount``, sleeping a tick before each, so the consumer finds nothing
    /// and waits, and signalling after each.
    private static func produce(into handover: Handover) {
        for number in 1...roundCount {
            Scheduler.sleep(ticks: 1)
            handover.waiting.append(number)
            handover.numberReady.signal()
        }
    }

    /// Takes numbers until it has ``roundCount``, waiting on the event whenever none is there.
    private static func consume(from handover: Handover) {
        while handover.taken.count < roundCount {
            if handover.waiting.isEmpty {
                handover.numberReady.wait()
            } else {
                handover.taken.append(handover.waiting.removeFirst())
            }
        }
    }

    /// Writes `numbers` as "1, 2, 3".
    private static func writeList(_ numbers: [Int], to console: inout Console) {
        for (index, number) in numbers.enumerated() {
            if index > 0 {
                console.write(", ")
            }

            console.write(decimal: UInt64(number))
        }
    }

    /// Writes `round` entries for `writer`, giving way after each.
    private static func play(_ writer: StaticString, into log: Log) {
        for round in 1...roundCount {
            log.entries.append(Entry(writer: writer, round: round))
            Scheduler.yield()
        }
    }

    /// Writes the log as one line: "ping 1, pong 1, …".
    private static func writeOrder(of log: Log, to console: inout Console) {
        console.write(lineStart)

        for (index, entry) in log.entries.enumerated() {
            if index > 0 {
                console.write(", ")
            }

            console.write(entry.writer)
            console.write(" ")
            console.write(decimal: UInt64(entry.round))
        }

        console.write("\n")
    }
}
