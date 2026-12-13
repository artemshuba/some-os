import Drivers
import Support

/// The boot's proof that the kernel runs threads, in three parts.
///
/// - Turns: two threads take turns writing to a shared log, each giving way after every entry,
///   while the boot thread gives way until both have finished; then their stacks are back.
/// - Sleep: the boot thread sleeps five ticks, while only the idle thread is left to run.
/// - An event and a join: a producer hands three numbers to a consumer, sleeping a tick before
///   each and signalling an event after; the consumer waits on the event whenever it has nothing
///   to take; the boot thread joins both.
///
/// It writes five lines after the heap's lines, which the boot test requires, and panics instead of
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
    }

    /// How many rounds each thread writes, and how many numbers the producer hands over.
    private static let roundCount = 3

    /// How long the boot thread sleeps, in ticks.
    private static let sleepTicks: UInt64 = 5

    /// The start of every line the demonstration writes.
    ///
    /// Part of the boot-test interface: the boot test requires the five lines whole,
    /// `THREAD_ORDER_LINE`, `THREAD_END_LINE`, `THREAD_SLEEP_LINE`, `THREAD_EVENT_LINE` and
    /// `THREAD_JOIN_LINE` in the Makefile. Change them with this text and with the lines' words
    /// below.
    private static let lineStart: StaticString = "SwiftOS: threads: "

    private static let stacksKeptReason: StaticString = "finished threads kept their stacks"
    private static let earlyWakeReason: StaticString = "a sleeping thread woke early"
    private static let handoverReason: StaticString = "the consumer took the wrong numbers"
    private static let joinReason: StaticString = "a joined thread had not finished"

    /// Runs the demonstration and writes its five lines.
    static func run(writingTo console: inout Console) {
        takeTurns(writingTo: &console)
        sleep(writingTo: &console)
        handOver(writingTo: &console)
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
        let consumer = Scheduler.spawn("consumer") { consume(from: handover) }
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

        console.write(lineStart)
        console.write("joined\n")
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
