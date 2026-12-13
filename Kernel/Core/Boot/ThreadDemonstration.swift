import Drivers
import Support

/// The boot's proof that the kernel runs threads: two threads take turns writing to a shared log,
/// each giving way after every entry, while the boot thread gives way until both have finished;
/// then their stacks are back in the region.
///
/// It writes two lines after the heap's lines, which the boot test requires, and panics instead of
/// the second when the stacks did not come back.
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

    /// How many rounds each thread writes.
    private static let roundCount = 3

    /// The start of every line the demonstration writes.
    ///
    /// Part of the boot-test interface: the boot test requires the two lines whole,
    /// `THREAD_ORDER_LINE` and `THREAD_END_LINE` in the Makefile. Change them with this text and
    /// with the lines' words below.
    private static let lineStart: StaticString = "SwiftOS: threads: "

    private static let stacksKeptReason: StaticString = "finished threads kept their stacks"

    /// Runs the demonstration and writes its two lines.
    static func run(writingTo console: inout Console) {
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

    #if SELFTEST_THREAD_OVERFLOW
        /// Overflows a thread's stack on purpose, in slot 1 of the region: a first thread keeps slot
        /// 0 by giving way for ever, and a second recurses without end. The thread-overflow test
        /// requires the panic of an overflow of a thread's stack, with an address in slot 1's guard.
        static func overflowAThreadStack() -> Never {
            Scheduler.spawn("holder") {
                while true {
                    Scheduler.yield()
                }
            }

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
