/// The scheduler's bookkeeping: which thread runs, which wait for their turn, which sleep until a
/// tick, and which have finished and wait to be reclaimed.
///
/// It decides and does not switch: ``depart(_:)`` takes the running thread off for its departure,
/// ``takeNext()`` names the thread to run next, and the caller switches to it. Between the two the
/// caller wakes whoever is due, the departing thread included: a thread that is about to wait can
/// be made ready again before it leaves, and then it simply goes on. ``switchAway(leaving:)`` does
/// both steps with nothing between. Turns go round in order: a thread that gives way joins the end of the
/// ready queue, and the thread at its front runs. When nobody is ready, the idle thread runs; it is
/// never in the queue, so it runs only when nothing else can.
///
/// A finished thread cannot give back the stack it still runs on, so it waits in a list until
/// ``takeFinished()``. The running thread is never in that list: a thread enters it only as it
/// leaves the CPU.
///
/// - Context: Thread, one caller at a time. The queue allocates, as arrays do.
public struct RunQueue<Thread: Schedulable> {
    /// What becomes of the running thread as it leaves the CPU.
    public enum Departure {
        /// It gives way and waits for another turn.
        case staysReady

        /// It sleeps until the timer's count reaches `tick`.
        case sleeps(untilTick: UInt64)

        /// It blocks until another thread makes it ready with ``makeReady(_:)``.
        case waits

        /// It is done for good.
        case finishes
    }

    /// A sleeping thread and the tick it wakes at.
    private struct Sleeper {
        /// The tick count at which the thread is due.
        let tick: UInt64

        /// The thread.
        let thread: Thread
    }

    /// The thread on the CPU.
    public private(set) var running: Thread

    /// The threads waiting for a turn, first in line first.
    private var ready: [Thread] = []

    /// The sleeping threads, the one due first first; threads due at the same tick in the order
    /// they fell asleep.
    private var sleeping: [Sleeper] = []

    /// The threads that finished since the last ``takeFinished()``, none of them running.
    private var finished: [Thread] = []

    /// The thread that runs when nobody is ready; nil until ``adoptIdle(_:)``.
    private var idle: Thread?

    /// Whether ``depart(_:)`` was called and ``takeNext()`` not yet.
    private var departing = false

    /// How many threads wait for a turn, the idle thread not counted.
    public var readyCount: Int { ready.count }

    /// How many threads sleep.
    public var sleepingCount: Int { sleeping.count }

    /// The tick the first sleeper is due at, or nil when nobody sleeps.
    public var nextWakeTick: UInt64? { sleeping.first?.tick }

    /// A queue whose only thread is `running`, the code on the CPU now.
    public init(running: Thread) {
        running.state = .running
        self.running = running
    }

    /// Makes `thread`, which is new, the idle thread: the one that runs when nobody is ready. It
    /// never joins the ready queue, and it never sleeps, waits or finishes.
    ///
    /// - Important: Traps unless the thread is new and there is no idle thread yet.
    public mutating func adoptIdle(_ thread: Thread) {
        precondition(thread.state == .new, "only a new thread can be the idle thread")
        precondition(idle == nil, "there is one idle thread")
        thread.state = .ready
        idle = thread
    }

    /// Puts `thread`, which is new or waiting, at the end of the line.
    ///
    /// - Important: Traps unless the thread is new or waiting.
    public mutating func makeReady(_ thread: Thread) {
        precondition(thread.state == .new || thread.state == .waiting, "only a new or waiting thread can be made ready")
        thread.state = .ready
        ready.append(thread)
    }

    /// Moves every sleeper due at or before tick `now` to the end of the line, in the order they
    /// are due.
    public mutating func wakeSleepers(atTick now: UInt64) {
        let dueCount = sleeping.prefix { $0.tick <= now }.count

        for sleeper in sleeping.prefix(dueCount) {
            sleeper.thread.state = .ready
            ready.append(sleeper.thread)
        }

        sleeping.removeFirst(dueCount)
    }

    /// Takes the running thread off the CPU for `departure` and returns the thread to run instead,
    /// as ``depart(_:)`` then ``takeNext()`` do.
    ///
    /// - Important: Traps as those two do.
    public mutating func switchAway(leaving departure: Departure) -> Thread? {
        depart(departure)
        return takeNext()
    }

    /// The first step of a switch: records what becomes of the running thread. A thread that stays
    /// ready joins the end of the line, unless it is the idle thread.
    ///
    /// - Important: Traps when the idle thread would sleep, wait or finish, and when the last
    ///   departure was not followed by ``takeNext()``.
    public mutating func depart(_ departure: Departure) {
        precondition(!departing, "a departure is followed by takeNext")
        departing = true

        let leaving = running
        let leavingIsIdle = leaving === idle

        switch departure {
        case .staysReady:
            leaving.state = .ready

            if !leavingIsIdle {
                ready.append(leaving)
            }
        case .sleeps(let tick):
            precondition(!leavingIsIdle, "the idle thread never sleeps")
            leaving.state = .sleeping
            fallAsleep(leaving, untilTick: tick)
        case .waits:
            precondition(!leavingIsIdle, "the idle thread never waits")
            leaving.state = .waiting
        case .finishes:
            precondition(!leavingIsIdle, "the idle thread never finishes")
            leaving.state = .finished
            finished.append(leaving)
        }
    }

    /// The second step of a switch: the first thread in line, or the idle thread when nobody is,
    /// now marked running. Returns nil when that is the thread that departed: it stays ready with
    /// nobody before it, or was made ready again since, and goes on running.
    ///
    /// - Important: Traps unless ``depart(_:)`` came first, and when nobody is ready and there is
    ///   no idle thread.
    public mutating func takeNext() -> Thread? {
        precondition(departing, "takeNext follows a departure")
        departing = false

        let next = nextInLine()
        next.state = .running

        guard next !== running else {
            return nil
        }

        running = next
        return next
    }

    /// The threads that finished since the last call, oldest first, which the queue now lets go.
    public mutating func takeFinished() -> [Thread] {
        let taken = finished
        finished = []
        return taken
    }

    /// Files `thread` among the sleepers after every one due at or before `tick`.
    private mutating func fallAsleep(_ thread: Thread, untilTick tick: UInt64) {
        let position = sleeping.firstIndex { $0.tick > tick } ?? sleeping.endIndex
        sleeping.insert(Sleeper(tick: tick, thread: thread), at: position)
    }

    /// The first thread in line, taken out of it, or the idle thread when nobody is.
    ///
    /// - Important: Traps when nobody is ready and there is no idle thread.
    private mutating func nextInLine() -> Thread {
        if !ready.isEmpty {
            return ready.removeFirst()
        }

        guard let idle else {
            preconditionFailure("a thread that leaves needs another to run, or an idle thread")
        }

        return idle
    }
}
