import SwiftOS

/// A typed domain that talks to another over channels: it hands pong a console, then makes round
/// trips with it, each request carrying the sender pong answers on; it checks that a wait ends when
/// its task is cancelled; and it finishes with a task still waiting, which the kernel must forget,
/// never wake, once ping's heap is gone.
public enum Ping: DomainProgram {
    public static let name: StaticString = "ping"

    /// How many round trips ping makes.
    public static let roundTrips = 1000

    /// How many requests the request channel holds.
    public static let requestCapacity = 4

    /// How many answers the answer channel holds.
    private static let answerCapacity = 4

    /// How many requests ping sends ahead of their answers: more than the request channel holds, so
    /// that ping waits for room as well as for answers.
    private static let window = 6

    /// Pong answers a number with its double; the doubles of 0 to ``roundTrips`` - 1 sum to this,
    /// 1000 × 999. A literal: a domain's constants are.
    private static let expectedSum = 999_000

    public static func run(_ grant: borrowing PingGrant) async {
        do throws(ChannelError) {
            let forPong = try await grant.consoles.receive()
            try await grant.handoff.send(forPong)

            let sum = try await makeRoundTrips(over: grant.requests)
            await grant.console.write(
                sum == expectedSum
                    ? "\(roundTrips) round trips with pong over a channel of \(requestCapacity), each answered on the sender it carried"
                    : "the answers did not add up")
        } catch {
            await grant.console.write("a channel failed before the round trips ended")
        }

        await grant.console.write(
            await cancelledWaitThrows() ? "a wait cancelled with its task threw cancelled" : "a cancelled wait went on")
        await leaveATaskWaiting()
    }

    /// Sends the numbers 0 to ``roundTrips`` - 1, each with a duplicate of the answer channel's
    /// sender, keeping ``window`` of them ahead of their answers; returns the sum of the answers.
    private static func makeRoundTrips(over requests: borrowing Sender<Pair<Int, Sender<Int>>>)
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
