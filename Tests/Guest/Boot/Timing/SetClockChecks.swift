import Support
import _Concurrency
import someOS

/// Checks of waits on a clock whose time the kernel sets, by tasks of the kernel, which also sees how
/// many waits the clock holds.
///
/// Every moment is a small number the checks move through in order, so each deadline comes exactly
/// when the time is set to it, and never by itself.
///
/// - Context: Thread, the boot thread, after `KernelExecutor.start()`.
enum SetClockChecks {
    /// What a wait for a message gave.
    private enum Outcome: Equatable {
        case message(Int)
        case deadline
        case failure(ChannelError)
    }

    /// The time on the clock, which its reader and the checks share.
    private final class SetTime {
        var nanoseconds: UInt64 = 0
    }

    /// The clock, its time and the capabilities the tasks use.
    ///
    /// Unchecked: the kernel lock serializes all access, and the boot thread reads the failure only
    /// after the event.
    private final class Bench: @unchecked Sendable {
        /// The time on the clock.
        let time: SetTime

        /// The clock.
        let clock: DomainClock

        /// The kernel's right to the clock.
        let right: MonotonicClock

        /// A right to the clock that the kernel made for a domain, so the kernel itself may not use it.
        let foreignRight: MonotonicClock

        /// The domain it was made for, which holds nothing else.
        let stranger = DomainRegistry.newHolder()

        /// The sender of the channel the tasks wait on.
        let sender: Sender<Int>

        /// The receiver of that channel.
        let receiver: Receiver<Int>

        /// What went wrong first, once ``done`` is signalled; nil when nothing did.
        var failure: StaticString?

        /// Signalled when the checks are done.
        let done = Event()

        init() {
            let time = SetTime()
            let clock = DomainClock { time.nanoseconds }
            let channel = DomainServices.makeChannel(
                of: Int.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: .kernel)

            self.time = time
            self.clock = clock
            right = DomainServices.mintClock(over: clock, heldBy: .kernel)
            foreignRight = DomainServices.mintClock(over: clock, heldBy: stranger)
            sender = channel.first
            receiver = channel.second
        }

        /// Waits for a message until `moment`, and says what came first.
        func waitForMessage(until moment: UInt64) async -> Outcome {
            do throws(ChannelError) {
                guard let message = try await receiver.receive(until: ClockInstant(nanoseconds: moment), on: right)
                else {
                    return .deadline
                }

                return .message(message)
            } catch {
                return .failure(error)
            }
        }

        /// Sleeps until `moment`; returns why the sleep ended before it, or nil when it did not.
        func sleep(until moment: UInt64) async -> ClockError? {
            do throws(ClockError) {
                try await right.sleep(until: ClockInstant(nanoseconds: moment))
                return nil
            } catch {
                return error
            }
        }

        /// Sleeps until the clock's start, a moment long gone, by the right the kernel does not hold.
        func sleepByForeignRight() async -> ClockError? {
            do throws(ClockError) {
                try await foreignRight.sleep(until: ClockInstant(nanoseconds: 0))
                return nil
            } catch {
                return error
            }
        }
    }

    /// Runs the checks in a task and waits for it; returns what went wrong first, or nil.
    static func run() -> StaticString? {
        let bench = Bench()

        Task {
            bench.failure = await firstFailure(on: bench)
            bench.done.signal()
        }

        bench.done.wait()
        return bench.failure
    }

    /// Makes the checks in order; returns what went wrong first, or nil.
    private static func firstFailure(on bench: Bench) async -> StaticString? {
        if let failure = await failureOfMessages(on: bench) {
            return failure
        }

        if let failure = await failureOfADeadline(on: bench) {
            return failure
        }

        if let failure = await failureOfSleeps(on: bench) {
            return failure
        }

        return await failureOfCancellation(on: bench)
    }

    /// A message that comes before the deadline, and one that comes with it.
    private static func failureOfMessages(on bench: Bench) async -> StaticString? {
        let early = Task { await bench.waitForMessage(until: 10) }
        await Task.yield()

        guard bench.clock.waitCount == 1 else {
            return "a wait with a deadline was not filed with its clock"
        }

        guard bench.sender.sendWithoutWaiting(1), await early.value == .message(1) else {
            return "a message did not end a wait before its deadline"
        }

        guard bench.clock.waitCount == 0 else {
            return "a message left the deadline of its wait with the clock"
        }

        let together = Task { await bench.waitForMessage(until: 10) }
        await Task.yield()
        bench.time.nanoseconds = 10

        guard bench.sender.sendWithoutWaiting(2), await together.value == .message(2) else {
            return "a deadline came before a message that was queued with it"
        }

        return bench.clock.waitCount == 0 ? nil : "a message that came with its deadline left it with the clock"
    }

    /// A deadline that comes with no message: not a nanosecond early, and once its moment is there.
    private static func failureOfADeadline(on bench: Bench) async -> StaticString? {
        let waiting = Task { await bench.waitForMessage(until: 20) }
        await Task.yield()
        bench.time.nanoseconds = 19
        await letTheSchedulerLook()

        guard bench.clock.waitCount == 1 else {
            return "a wait ended before its deadline"
        }

        bench.time.nanoseconds = 20

        guard await waiting.value == .deadline, bench.clock.waitCount == 0 else {
            return "a deadline did not end its wait"
        }

        return nil
    }

    /// On the kernel executor the receiver cannot resume between the send and cancellation.
    private static func failureOfCancellation(on bench: Bench) async -> StaticString? {
        let cancelled = Task { await bench.waitForMessage(until: 31) }
        await Task.yield()
        guard bench.clock.waitCount == 1 else { return "the cancelled receiver never waited" }
        cancelled.cancel()
        bench.time.nanoseconds = 31

        guard await cancelled.value == .failure(.cancelled), bench.clock.waitCount == 0 else {
            return "a deadline won over cancellation or left a wait"
        }

        let sent = Task { await bench.waitForMessage(until: 32) }
        await Task.yield()
        guard bench.clock.waitCount == 1 else { return "the second receiver never waited" }
        guard bench.sender.sendWithoutWaiting(3) else { return "the message could not be queued" }
        sent.cancel()
        bench.time.nanoseconds = 32

        guard await sent.value == .message(3) else { return "cancellation won over an already queued message" }

        return bench.clock.waitCount == 0 ? nil : "a cancelled receiver left its deadline"
    }

    /// Sleeps: one cancelled, one whose clock another holder leaves, and one by a right not held.
    private static func failureOfSleeps(on bench: Bench) async -> StaticString? {
        let cancelled = Task { await bench.sleep(until: 30) }
        await Task.yield()
        cancelled.cancel()

        guard await cancelled.value == .cancelled, bench.clock.waitCount == 0 else {
            return "a cancelled sleep did not end as cancelled, or stayed with the clock"
        }

        guard await bench.sleepByForeignRight() == .closed else {
            return "a right to a clock worked for a holder it was not given to"
        }

        let sleeping = Task { await bench.sleep(until: 30) }
        await Task.yield()
        TypedDomain.asKernel { DomainRegistry.end(bench.stranger) }

        guard bench.clock.waitCount == 1, await bench.sleepByForeignRight() == .closed else {
            return "the end of one holder of a clock ended another's wait, or left its right open"
        }

        bench.time.nanoseconds = 30

        guard await sleeping.value == nil, bench.clock.waitCount == 0 else {
            return "a sleep did not end at its moment"
        }

        return nil
    }

    /// Suspends the calling task over a tick, so that the scheduler looks at the clocks meanwhile.
    private static func letTheSchedulerLook() async {
        // Nobody cancels the task, the only thing that ends the sleep early.
        try? await KernelClock.sleep(ticks: 1)
    }
}
