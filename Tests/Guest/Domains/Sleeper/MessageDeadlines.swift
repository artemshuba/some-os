import someOS

/// Sleeper's checks of waits for a message with a deadline: what each wait gives, whichever comes
/// first.
struct MessageDeadlines {
    /// What a wait gave.
    private enum Outcome: Equatable {
        case message(Int)
        case deadline
        case failure(ChannelError)
    }

    /// A sender another task uses, then closes by letting it go.
    private final class LentSender: Sendable {
        private let sender: Sender<Int>

        init(_ sender: consuming Sender<Int>) {
            self.sender = sender
        }

        /// Sends `value`; the channel has room.
        func send(_ value: Int) async {
            try? await sender.send(value)
        }
    }

    /// The message queued before a wait begins.
    private static let queuedMessage = 7

    /// The message sent while a wait goes on.
    private static let laterMessage = 8

    /// How far ahead a deadline lies that is to come, in nanoseconds.
    let shortWaitNanoseconds: UInt64

    /// How far ahead a deadline lies that is never to come, in nanoseconds.
    let longWaitNanoseconds: UInt64

    /// Makes the checks on one channel; returns what went wrong, or nil.
    func firstFailure(on clock: borrowing MonotonicClock) async -> StaticString? {
        do throws(ChannelError) {
            let channel = try makeChannel(of: Int.self, capacity: 1)
            let receiver = channel.second
            try await channel.first.send(Self.queuedMessage)
            let past = clock.now()

            guard await outcome(of: receiver, until: past, on: clock) == .message(Self.queuedMessage) else {
                return "a queued message did not come before a deadline that had passed"
            }

            guard await outcome(of: receiver, until: past, on: clock) == .deadline else {
                return "a deadline that had passed did not end a wait for nothing"
            }

            // The task sends once this one waits, and then closes the channel's only sender.
            Self.sendLater(Self.laterMessage, on: channel.first)
            let distant = clock.now().advanced(byNanoseconds: longWaitNanoseconds)

            guard await outcome(of: receiver, until: distant, on: clock) == .message(Self.laterMessage) else {
                return "a message did not come before a distant deadline"
            }

            guard await outcome(of: receiver, until: distant, on: clock) == .failure(.closed) else {
                return "a channel without senders did not end a wait before its deadline"
            }
        } catch {
            return "a channel could not be made"
        }

        return await failureOfAnEarlierDeadline(on: clock)
    }

    /// Starts a task that sends `value` and then closes `sender`.
    private static func sendLater(_ value: Int, on sender: consuming Sender<Int>) {
        let lent = LentSender(sender)
        Task { await lent.send(value) }
    }

    /// Waits with a distant deadline until a message comes, then with a near one until it passes;
    /// returns what went wrong, or nil.
    private func failureOfAnEarlierDeadline(on clock: borrowing MonotonicClock) async -> StaticString? {
        do throws(ChannelError) {
            let channel = try makeChannel(of: Int.self, capacity: 1)
            let sender = channel.first
            let receiver = channel.second
            Self.sendLater(Self.laterMessage, on: try sender.duplicate())
            let distant = clock.now().advanced(byNanoseconds: longWaitNanoseconds)

            guard await outcome(of: receiver, until: distant, on: clock) == .message(Self.laterMessage) else {
                return "a message did not come before the first of two deadlines"
            }

            let near = clock.now().advanced(byNanoseconds: shortWaitNanoseconds)

            guard await outcome(of: receiver, until: near, on: clock) == .deadline, clock.now() >= near else {
                return "a wait did not end at a deadline earlier than the last"
            }

            _ = consume sender
            return nil
        } catch {
            return "a channel could not be made"
        }
    }

    /// Waits on `receiver` until `deadline`, and says what came first.
    private func outcome(
        of receiver: borrowing Receiver<Int>, until deadline: ClockInstant, on clock: borrowing MonotonicClock
    ) async -> Outcome {
        do throws(ChannelError) {
            guard let message = try await receiver.receive(until: deadline, on: clock) else {
                return .deadline
            }

            return .message(message)
        } catch {
            return .failure(error)
        }
    }
}
