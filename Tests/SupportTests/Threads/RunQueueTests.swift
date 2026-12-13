import Testing

@testable import Support

/// The run queue's decisions, over a stand-in for threads and a pretend context switch: turns in
/// order, a thread alone that keeps running, and finished threads handed back only once off the
/// CPU.
@Suite struct RunQueueTests {
    /// A thread with a name and nothing else.
    private final class FakeThread: Schedulable {
        let name: String
        var state = ThreadState.new

        init(_ name: String) {
            self.name = name
        }
    }

    /// One of the threads of ``thePingPongOfTheBootRunsInTurns()``: it does `steps` steps, one per
    /// turn, then finishes.
    private final class Player {
        let thread: FakeThread
        let steps: Int
        var done = 0

        init(_ name: String, steps: Int) {
            thread = FakeThread(name)
            self.steps = steps
        }
    }

    /// More turns than the ping-pong needs, many times over: its two players take eight.
    private static let turnBudget = 100

    @Test func threadsTakeTurnsInTheOrderTheyBecameReady() {
        let boot = FakeThread("boot")
        let first = FakeThread("first")
        let second = FakeThread("second")
        var queue = RunQueue(running: boot)
        queue.makeReady(first)
        queue.makeReady(second)

        var order: [String] = []

        for _ in 0..<6 {
            order.append(queue.switchAway(leaving: .staysReady)?.name ?? "none")
        }

        #expect(order == ["first", "second", "boot", "first", "second", "boot"])
    }

    @Test func aThreadAloneGoesOnRunning() {
        let boot = FakeThread("boot")
        var queue = RunQueue(running: boot)

        let next1 = queue.switchAway(leaving: .staysReady)
        #expect(next1 == nil)
        #expect(queue.running === boot)
        #expect(boot.state == .running)
    }

    @Test func statesFollowTheTurns() {
        let boot = FakeThread("boot")
        let other = FakeThread("other")
        var queue = RunQueue(running: boot)
        #expect(boot.state == .running)

        queue.makeReady(other)
        #expect(other.state == .ready)

        _ = queue.switchAway(leaving: .staysReady)
        #expect(boot.state == .ready)
        #expect(other.state == .running)
        #expect(queue.readyCount == 1)
    }

    @Test func aFinishedThreadIsHandedBackOnceAndNeverWhileRunning() {
        let boot = FakeThread("boot")
        let worker = FakeThread("worker")
        var queue = RunQueue(running: boot)
        queue.makeReady(worker)

        _ = queue.switchAway(leaving: .staysReady)
        #expect(queue.takeFinished().isEmpty)

        let next = queue.switchAway(leaving: .finishes)
        #expect(next === boot)
        #expect(worker.state == .finished)

        let finished = queue.takeFinished()
        #expect(finished.count == 1)
        #expect(finished.first === worker)
        #expect(queue.takeFinished().isEmpty)
        #expect(queue.readyCount == 0)
    }

    @Test func sleepersWakeInTheOrderTheyAreDueAndNotBefore() {
        let boot = FakeThread("boot")
        let late = FakeThread("late")
        let early = FakeThread("early")
        let alsoEarly = FakeThread("alsoEarly")
        var queue = RunQueue(running: boot)
        queue.makeReady(late)
        queue.makeReady(early)
        queue.makeReady(alsoEarly)

        // Each of the three runs in turn and falls asleep; the boot thread runs again last.
        _ = queue.switchAway(leaving: .staysReady)
        _ = queue.switchAway(leaving: .sleeps(untilTick: 9))
        _ = queue.switchAway(leaving: .sleeps(untilTick: 5))
        _ = queue.switchAway(leaving: .sleeps(untilTick: 5))
        #expect(queue.running === boot)
        #expect(late.state == .sleeping)
        #expect(queue.sleepingCount == 3)
        #expect(queue.nextWakeTick == 5)

        queue.wakeSleepers(atTick: 4)
        #expect(queue.readyCount == 0)

        queue.wakeSleepers(atTick: 5)
        #expect(queue.readyCount == 2)
        #expect(early.state == .ready)
        let next1 = queue.switchAway(leaving: .staysReady)
        #expect(next1 === early)
        let next2 = queue.switchAway(leaving: .staysReady)
        #expect(next2 === alsoEarly)

        queue.wakeSleepers(atTick: 100)
        #expect(queue.nextWakeTick == nil)
        #expect(late.state == .ready)
        #expect(queue.readyCount == 3)
    }

    @Test func theIdleThreadRunsOnlyWhenNobodyIsReady() {
        let boot = FakeThread("boot")
        let idle = FakeThread("idle")
        let worker = FakeThread("worker")
        var queue = RunQueue(running: boot)
        queue.adoptIdle(idle)
        let next1 = queue.switchAway(leaving: .staysReady)
        #expect(next1 == nil)

        // The boot thread blocks with nobody ready: the idle thread runs.
        let next2 = queue.switchAway(leaving: .waits)
        #expect(next2 === idle)
        #expect(boot.state == .waiting)
        let next3 = queue.switchAway(leaving: .staysReady)
        #expect(next3 == nil)

        // Work arrives: the idle thread gives way and does not join the line.
        queue.makeReady(boot)
        queue.makeReady(worker)
        let next4 = queue.switchAway(leaving: .staysReady)
        #expect(next4 === boot)
        #expect(idle.state == .ready)
        #expect(queue.readyCount == 1)
        let next5 = queue.switchAway(leaving: .staysReady)
        #expect(next5 === worker)
        let next6 = queue.switchAway(leaving: .finishes)
        #expect(next6 === boot)
        let next7 = queue.switchAway(leaving: .sleeps(untilTick: 1))
        #expect(next7 === idle)
    }

    @Test func aWaitingThreadRunsOnlyOnceMadeReady() {
        let boot = FakeThread("boot")
        let idle = FakeThread("idle")
        let waiter = FakeThread("waiter")
        var queue = RunQueue(running: boot)
        queue.adoptIdle(idle)
        queue.makeReady(waiter)

        let next1 = queue.switchAway(leaving: .staysReady)
        #expect(next1 === waiter)
        let next2 = queue.switchAway(leaving: .waits)
        #expect(next2 === boot)
        let next3 = queue.switchAway(leaving: .staysReady)
        #expect(next3 == nil)

        queue.makeReady(waiter)
        #expect(waiter.state == .ready)
        let next4 = queue.switchAway(leaving: .staysReady)
        #expect(next4 === waiter)
    }

    /// The executor's case: its thread departs to wait for jobs, and a job arrives before the next
    /// thread is chosen, which makes it ready again. It must go on running, not trap or wait.
    @Test func aThreadMadeReadyWhileItDepartsGoesOn() {
        let executor = FakeThread("executor")
        let idle = FakeThread("idle")
        var queue = RunQueue(running: executor)
        queue.adoptIdle(idle)

        queue.depart(.waits)
        #expect(executor.state == .waiting)
        queue.makeReady(executor)
        let next = queue.takeNext()

        #expect(next == nil)
        #expect(queue.running === executor)
        #expect(executor.state == .running)
        #expect(idle.state == .ready)
        #expect(queue.readyCount == 0)
    }

    /// The boot's demonstration with the switch pretended: two threads take turns writing, each
    /// giving way after a step, and the boot thread gives way until both have finished, then takes
    /// back what they leave.
    @Test func thePingPongOfTheBootRunsInTurns() {
        let boot = FakeThread("boot")
        let players = [Player("ping", steps: 3), Player("pong", steps: 3)]
        var queue = RunQueue(running: boot)
        var written: [String] = []
        var reclaimed: [String] = []

        for player in players {
            queue.makeReady(player.thread)
        }

        var turns = 0

        // A queue that hands out turns wrongly could keep the players from finishing: the budget
        // turns that into a failure instead of a hang.
        while players.contains(where: { $0.thread.state != .finished }), turns < Self.turnBudget {
            _ = queue.switchAway(leaving: .staysReady)
            reclaimed += queue.takeFinished().map(\.name)

            // Each player's turn: a step, then give way, or finish after its last step.
            while let player = players.first(where: { $0.thread === queue.running }), turns < Self.turnBudget {
                turns += 1

                if player.done < player.steps {
                    player.done += 1
                    written.append("\(player.thread.name) \(player.done)")
                    _ = queue.switchAway(leaving: .staysReady)
                } else {
                    _ = queue.switchAway(leaving: .finishes)
                }

                reclaimed += queue.takeFinished().map(\.name)
            }
        }

        #expect(written == ["ping 1", "pong 1", "ping 2", "pong 2", "ping 3", "pong 3"])
        #expect(reclaimed == ["ping", "pong"])
        #expect(queue.running === boot)
        #expect(queue.readyCount == 0)
    }
}
