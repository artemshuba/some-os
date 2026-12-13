import SwiftOS

/// A typed domain that asks the counter about each number, one at a time, on a channel of its own
/// for each answer. When that channel closes unanswered the counter died serving it, and its
/// supervisor started it again: the client asks again, with the number marked as asked before.
public enum Client: DomainProgram {
    public static let name: StaticString = "client"

    /// Added to a number asked again, so that the counter's next life gets a code it has not seen.
    private static let askedAgainOffset = 1000

    /// What came of one request.
    private enum Reply {
        /// The counter answered this.
        case answer(Int)

        /// The answer's channel closed unanswered: the counter died serving it.
        case counterDied

        /// The request could not be sent: the counter is gone for good, or no channel for the answer
        /// could be made.
        case counterGone
    }

    public static func run(_ grant: borrowing ClientGrant) async {
        var answered = 0
        var restarts = 0

        for number in 1...grant.count {
            var code = number

            ask: while true {
                switch await ask(code, on: grant.requests) {
                case .answer(let answer):
                    answered += answer == code + 1 ? 1 : 0
                    break ask

                case .counterDied:
                    restarts += 1
                    code = number + askedAgainOffset

                case .counterGone:
                    break ask
                }
            }
        }

        let restartWord = restarts == 1 ? "restart" : "restarts"
        await grant.console.write(
            "asked the counter \(grant.count) times, got \(answered) answers across \(restarts) \(restartWord)")
    }

    /// Sends `code` with a sender of a new channel, and waits for the answer on it.
    private static func ask(_ code: Int, on requests: borrowing Sender<Pair<Int, Sender<Int>>>) async -> Reply {
        do throws(ChannelError) {
            let answers = try makeChannel(of: Int.self, capacity: 1)
            let answerSender = answers.first
            let answerReceiver = answers.second
            try await requests.send(Pair(code, answerSender))

            do throws(ChannelError) {
                return .answer(try await answerReceiver.receive())
            } catch {
                return .counterDied
            }
        } catch {
            return .counterGone
        }
    }
}
