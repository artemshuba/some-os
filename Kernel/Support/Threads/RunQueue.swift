/// The scheduler's bookkeeping: which thread runs on each core, which wait for their turn, which
/// sleep until a tick, and which have finished and wait to be reclaimed.
///
/// It decides and does not switch: ``depart(_:on:)`` takes a core's running thread off for its
/// departure, ``takeNext(on:)`` names the thread that core runs next, and the caller switches to it.
/// Between the two the caller wakes whoever is due, the departing thread included: a thread that is
/// about to wait can be made ready again before it leaves, and then it simply goes on.
/// ``switchAway(leaving:on:)`` does both steps with nothing between. Turns go round in order, one
/// line for every core: a thread that gives way joins the end of the ready queue, and the thread at
/// its front runs on whichever core asks next. When nobody is ready, a core runs its own idle thread;
/// an idle thread is never in the line, so it runs only when nothing else can, and only on its core.
///
/// A finished thread cannot give back the stack it still runs on, so it waits in a list until
/// ``takeFinished()``. A running thread is never in that list: a thread enters it only as it
/// leaves its core.
///
/// - Context: Thread, one caller at a time, whichever core it runs on. The queue allocates, as
///   arrays do.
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

    /// The thread on each core; nil for a core that has not joined.
    private var running = PerCore<Thread?>(repeating: nil)

    /// Each core's thread for when nobody is ready; nil until the core has one.
    private var idle = PerCore<Thread?>(repeating: nil)

    /// For each core, whether ``depart(_:on:)`` was called and ``takeNext(on:)`` not yet.
    private var departing = PerCore<Bool>(repeating: false)

    /// The threads waiting for a turn, first in line first.
    private var ready: [Thread] = []

    /// The sleeping threads, the one due first first; threads due at the same tick in the order
    /// they fell asleep.
    private var sleeping: [Sleeper] = []

    /// The threads that finished since the last ``takeFinished()``, none of them running.
    private var finished: [Thread] = []

    /// How many threads wait for a turn, the idle thread not counted.
    public var readyCount: Int { ready.count }

    /// How many threads sleep.
    public var sleepingCount: Int { sleeping.count }

    /// The tick the first sleeper is due at, or nil when nobody sleeps.
    public var nextWakeTick: UInt64? { sleeping.first?.tick }

    /// A queue whose only thread is `running`, the code on `core` now.
    public init(running: Thread, on core: CoreIndex) {
        running.state = .running
        self.running[core.rawValue] = running
    }

    /// The thread on `core`, or nil when the core has not joined.
    public func running(on core: CoreIndex) -> Thread? {
        running[core.rawValue]
    }

    /// Whether `core` runs its idle thread: it has joined, and nobody was ready when it last looked.
    public func isIdling(_ core: CoreIndex) -> Bool {
        guard let idleThread = idle[core.rawValue] else {
            return false
        }

        return running[core.rawValue] === idleThread
    }

    /// Makes `thread`, which is new, `core`'s idle thread: the one that runs there when nobody is
    /// ready. It never joins the ready queue, and it never sleeps, waits or finishes.
    ///
    /// - Important: Traps unless the thread is new and the core has no idle thread yet.
    public mutating func adoptIdle(_ thread: Thread, for core: CoreIndex) {
        precondition(thread.state == .new, "only a new thread can be an idle thread")
        precondition(idle[core.rawValue] == nil, "a core has one idle thread")
        thread.state = .ready
        idle[core.rawValue] = thread
    }

    /// Joins `core`, which runs nothing the queue knows of yet, with `thread`, the new thread the
    /// core already runs: it becomes the core's idle thread, running now.
    ///
    /// - Important: Traps unless the thread is new and the core has neither a running nor an idle
    ///   thread.
    public mutating func join(_ core: CoreIndex, runningIdle thread: Thread) {
        precondition(running[core.rawValue] == nil, "a core joins once")
        adoptIdle(thread, for: core)
        thread.state = .running
        running[core.rawValue] = thread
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

    /// Takes `core`'s running thread off for `departure` and returns the thread to run there
    /// instead, as ``depart(_:on:)`` then ``takeNext(on:)`` do.
    ///
    /// - Important: Traps as those two do.
    public mutating func switchAway(leaving departure: Departure, on core: CoreIndex) -> Thread? {
        depart(departure, on: core)
        return takeNext(on: core)
    }

    /// The first step of a switch on `core`: records what becomes of its running thread. A thread
    /// that stays ready joins the end of the line, unless it is the core's idle thread.
    ///
    /// - Important: Traps when the core has not joined, when an idle thread would sleep, wait or
    ///   finish, and when the core's last departure was not followed by ``takeNext(on:)``.
    public mutating func depart(_ departure: Departure, on core: CoreIndex) {
        precondition(!departing[core.rawValue], "a departure is followed by takeNext")

        guard let leaving = running[core.rawValue] else {
            preconditionFailure("only a core that joined departs")
        }

        departing[core.rawValue] = true
        let leavingIsIdle = leaving === idle[core.rawValue]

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

    /// The second step of a switch on `core`: the first thread in line, or the core's idle thread
    /// when nobody is, now marked running there. Returns nil when that is the thread that departed:
    /// it stays ready with nobody before it, or was made ready again since, and goes on running.
    ///
    /// - Important: Traps unless ``depart(_:on:)`` came first on the core, and when nobody is ready
    ///   and the core has no idle thread.
    public mutating func takeNext(on core: CoreIndex) -> Thread? {
        precondition(departing[core.rawValue], "takeNext follows a departure")
        departing[core.rawValue] = false

        let next = nextInLine(for: core)
        next.state = .running

        guard next !== running[core.rawValue] else {
            return nil
        }

        running[core.rawValue] = next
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

    /// The first thread in line, taken out of it, or `core`'s idle thread when nobody is.
    ///
    /// - Important: Traps when nobody is ready and the core has no idle thread.
    private mutating func nextInLine(for core: CoreIndex) -> Thread {
        if !ready.isEmpty {
            return ready.removeFirst()
        }

        guard let idleThread = idle[core.rawValue] else {
            preconditionFailure("a thread that leaves needs another to run, or an idle thread")
        }

        return idleThread
    }
}
