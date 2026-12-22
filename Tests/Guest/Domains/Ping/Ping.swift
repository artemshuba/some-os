import someOS

/// A typed domain that talks to another over channels: it hands pong a console, then makes round
/// trips with it, each request carrying the sender pong answers on; it checks that a wait ends when
/// its task is cancelled, that a woken sender cancelled before it sends keeps no other sender
/// waiting, and that capabilities it sends away still count against it; and it finishes with a task
/// still waiting, which the kernel must forget, never wake, once ping's heap is gone.
public enum Ping: DomainProgram {
    /// A sender that tasks of ping share, so that two can wait for room on one channel.
    private final class SharedSender: Sendable {
        /// The sender both tasks send on.
        let sender: Sender<Int>

        init(_ sender: consuming Sender<Int>) {
            self.sender = sender
        }

        /// Sends `value`; returns whether it was sent.
        func send(_ value: Int) async -> Bool {
            do throws(ChannelError) {
                try await sender.send(value)
                return true
            } catch {
                return false
            }
        }
    }

    public static let name: StaticString = "ping"

    /// How many requests the request channel holds.
    public static let requestCapacity = 4

    /// How many answers the answer channel holds.
    private static let answerCapacity = 4

    /// How many requests ping sends ahead of their answers: more than the request channel holds, so
    /// that ping waits for room as well as for answers.
    private static let window = 6

    /// How many times ping gives way before it gives up on a woken sender: far more turns than a
    /// sender needs to retry and send.
    private static let settlingYields = 20

    public static func run(_ grant: borrowing PingGrant) async {
        do throws(ChannelError) {
            let forPong = try await grant.consoles.receive()
            try await grant.handoff.send(forPong)

            let sum = try await makeRoundTrips(grant.roundTrips, over: grant.requests)

            // Pong answers a number with its double; the doubles of 0 to n - 1 sum to n × (n - 1).
            await grant.console.write(
                sum == grant.roundTrips * (grant.roundTrips - 1)
                    ? "\(grant.roundTrips) round trips with pong over a channel of \(requestCapacity), each answered on the sender it carried"
                    : "the answers did not add up")
        } catch {
            await grant.console.write("a channel failed before the round trips ended")
        }

        await grant.console.write(
            await cancelledWaitThrows() ? "a wait cancelled with its task threw cancelled" : "a cancelled wait went on")
        await grant.console.write(
            await cancelledWakeLetsTheNextSenderThrough()
                ? "a woken sender cancelled before it sent let the next one through"
                : "a woken sender cancelled before it sent kept the next one waiting")

        let nested = await nestedChannelsBeforeRefusal()
        let limit = grant.slotLimit

        // Each costs one slot; ping holds a few others.
        await grant.console.write(
            nested > limit / 2 && nested < limit
                ? "channels sent away inside messages still counted against its \(limit) slots: refused after \(nested)"
                : "channels sent away inside messages did not count against its \(limit) slots: \(nested) went")
        await leaveATaskWaiting()
    }

    /// Sends the numbers 0 to `roundTrips` - 1, each with a duplicate of the answer channel's
    /// sender, keeping ``window`` of them ahead of their answers; returns the sum of the answers.
    private static func makeRoundTrips(_ roundTrips: Int, over requests: borrowing Sender<Pair<Int, Sender<Int>>>)
        async throws(ChannelError)
        -> Int
    {
        let answers = try makeChannel(of: Int.self, capacity: answerCapacity)
        let answerSender = answers.first
        let answerReceiver = answers.second
        var sent = 0
        var sum = 0

        for received in 0..<roundTrips {
            while sent < roundTrips, sent - received < window {
                try await requests.send(Pair(sent, try answerSender.duplicate()))
                sent += 1
            }

            sum += try await answerReceiver.receive()
        }

        return sum
    }

    /// Fills a channel of one, lets two tasks wait to send on it, then takes the message, which
    /// wakes them, and cancels the first before it runs; returns whether the first gave up and the
    /// second sent.
    private static func cancelledWakeLetsTheNextSenderThrough() async -> Bool {
        do throws(ChannelError) {
            let channel = try makeChannel(of: Int.self, capacity: 1)
            let shared = SharedSender(channel.first)
            let receiver = channel.second
            try await shared.sender.send(0)

            let first = Task { await shared.send(1) }
            let second = Task { await shared.send(2) }

            // Both run and wait for room. The receive finds the message without suspending, so the
            // first is cancelled before it can try again.
            await Task.yield()
            _ = try await receiver.receive()
            first.cancel()
            let firstSent = await first.value

            // A second that waits for nothing more has sent by now; one stranded is cancelled, so
            // that it ends.
            for _ in 0..<settlingYields {
                await Task.yield()
            }

            second.cancel()
            let secondSent = await second.value
            _ = consume receiver
            return !firstSent && secondSent
        } catch {
            return false
        }
    }

    /// Sends the receivers of new channels into one channel until the kernel refuses a new one;
    /// returns how many it sent, at most the channel's capacity. Each receiver on its way is the
    /// kernel's to hold, but its slot is still charged to ping, so the kernel refuses before the
    /// channel is full.
    private static func nestedChannelsBeforeRefusal() async -> Int {
        do throws(ChannelError) {
            let outer = try makeChannel(of: Receiver<Int>.self, capacity: maximumChannelCapacity)
            let outerSender = outer.first
            let outerReceiver = outer.second
            var sent = 0

            while sent < maximumChannelCapacity {
                let inner: Pair<Sender<Int>, Receiver<Int>>

                do throws(ChannelError) {
                    inner = try makeChannel(of: Int.self, capacity: 1)
                } catch {
                    break
                }

                let innerSender = inner.first
                let innerReceiver = inner.second
                _ = consume innerSender
                try await outerSender.send(innerReceiver)
                sent += 1
            }

            _ = consume outerSender
            _ = consume outerReceiver
            return sent
        } catch {
            return maximumChannelCapacity
        }
    }

    /// Starts a task that waits on a channel of its own, which nobody sends on, and lets it begin
    /// waiting. Ping then finishes with it still waiting: its end closes that channel's sender, which
    /// would wake the task if the kernel had not forgotten it first.
    private static func leaveATaskWaiting() async {
        Task {
            do throws(ChannelError) {
                let channel = try makeChannel(of: Int.self, capacity: 1)
                let sender = channel.first
                let receiver = channel.second
                _ = try await receiver.receive()
                _ = consume sender
            } catch {
                return
            }
        }

        await Task.yield()
    }

    /// Waits for a message in a child task that is then cancelled; returns whether the wait threw
    /// ``ChannelError/cancelled``.
    private static func cancelledWaitThrows() async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                do throws(ChannelError) {
                    let channel = try makeChannel(of: Int.self, capacity: 1)
                    let sender = channel.first
                    let receiver = channel.second
                    _ = try await receiver.receive()
                    _ = consume sender
                    return false
                } catch {
                    return error == .cancelled
                }
            }

            // The child runs first and waits; then the group is cancelled.
            await Task.yield()
            group.cancelAll()
            return await group.next() ?? false
        }
    }
}
