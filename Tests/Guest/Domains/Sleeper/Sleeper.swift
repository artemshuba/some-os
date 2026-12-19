import someOS

/// A typed domain that waits for moments on a clock: it sleeps, waits for messages until a deadline,
/// cancels both, and finishes with two tasks still waiting, which the clock must forget, never wake,
/// once sleeper's heap is gone.
///
/// A life told to fault does so while its first task waits for a deadline on the clock it was lent;
/// the next life waits on the same clock.
public enum Sleeper: DomainProgram {
    public static let name: StaticString = "sleeper"

    /// How far ahead a deadline lies that is to come: a tick of the kernel's, in nanoseconds.
    private static let shortWaitNanoseconds: UInt64 = 10_000_000

    /// How far ahead a deadline lies that is never to come within a boot: an hour, in nanoseconds.
    private static let longWaitNanoseconds: UInt64 = 3_600_000_000_000

    /// How often sleeper reads the clock to see that it does not go back.
    private static let readingCount = 8

    public static func run(_ grant: borrowing SleeperGrant) async {
        do throws(ChannelError) {
            if try await grant.faults.receive() {
                await grant.console.write("faults on purpose while it waits for a deadline")
                try await faultWhileWaiting(on: grant.clock)
                return
            }

            let shared = SharedClock(try await grant.ownClocks.receive())
            let failure = await firstFailure(on: grant.clock, sharing: shared)
            await grant.console.write(
                failure.map { "\($0)" }
                    ?? "slept to its deadlines, took messages before theirs, and cancelled waits threw cancelled")
            await leaveTasksWaiting(on: shared)
        } catch {
            await grant.console.write("a channel failed")
        }
    }

    /// Waits for a deadline that does not come, while another task of the domain fails a check.
    private static func faultWhileWaiting(on clock: borrowing MonotonicClock) async throws(ChannelError) {
        let channel = try makeChannel(of: Int.self, capacity: 1)
        let sender = channel.first
        let receiver = channel.second
        let distant = clock.now().advanced(byNanoseconds: longWaitNanoseconds)

        // It runs once the first task waits.
        Task {
            precondition(distant.nanoseconds == 0, "sleeper faults on purpose")
        }

        _ = try await receiver.receive(until: distant, on: clock)
        _ = consume sender
    }

    /// Makes every check; returns what went wrong first, or nil.
    private static func firstFailure(
        on clock: borrowing MonotonicClock, sharing shared: SharedClock
    ) async -> StaticString? {
        if let failure = await failureOfSleep(on: clock) {
            return failure
        }

        let messages = MessageDeadlines(
            shortWaitNanoseconds: shortWaitNanoseconds, longWaitNanoseconds: longWaitNanoseconds)

        if let failure = await messages.firstFailure(on: clock) {
            return failure
        }

        return await failureOfCancellation(on: clock, sharing: shared)
    }

    /// Reads the clock, then sleeps to a deadline and to one that has passed; returns what went wrong,
    /// or nil.
    private static func failureOfSleep(on clock: borrowing MonotonicClock) async -> StaticString? {
        var latest = clock.now()

        for _ in 0..<readingCount {
            let reading = clock.now()

            guard reading >= latest else {
                return "its clock went back"
            }

            latest = reading
        }

        let deadline = latest.advanced(byNanoseconds: shortWaitNanoseconds)

        do throws(ClockError) {
            try await clock.sleep(until: deadline)
            try await clock.sleep(until: latest)
        } catch {
            return "a sleep failed"
        }

        return clock.now() >= deadline ? nil : "a sleep ended before its deadline"
    }

    /// Cancels a sleep and a wait for a message whose deadlines are far away; returns what went
    /// wrong, or nil.
    private static func failureOfCancellation(
        on clock: borrowing MonotonicClock, sharing shared: SharedClock
    ) async -> StaticString? {
        let distant = clock.now().advanced(byNanoseconds: longWaitNanoseconds)
        let sleeping = Task { await shared.sleep(until: distant) }
        let waiting = Task { await shared.waitForNothing(until: distant) }

        // Both run, and wait, before this task goes on.
        await Task.yield()
        sleeping.cancel()
        waiting.cancel()

        let sleepError = await sleeping.value
        let waitError = await waiting.value
        return sleepError == .cancelled && waitError == .cancelled ? nil : "a cancelled wait did not throw cancelled"
    }

    /// Leaves one task asleep and one waiting for a message, both with a deadline no clock reaches.
    private static func leaveTasksWaiting(on shared: SharedClock) async {
        let never = ClockInstant(nanoseconds: .max)
        Task { await shared.sleep(until: never) }
        Task { await shared.waitForNothing(until: never) }
        await Task.yield()
    }
}
