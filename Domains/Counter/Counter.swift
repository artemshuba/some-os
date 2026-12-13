import SwiftOS

/// A typed domain that answers each request's code with the code plus one, and fails a run-time
/// check on the code its grant names. Its supervisor starts it again with the same receiver, so the
/// requests that wait there are served by its next life. It finishes when no sender is left.
public enum Counter: DomainProgram {
    public static let name: StaticString = "counter"

    public static func run(_ grant: borrowing CounterGrant) async {
        while true {
            let request: Pair<Int, Sender<Int>>

            do throws(ChannelError) {
                request = try await grant.requests.receive()
            } catch {
                return
            }

            let code = request.first
            let answerSender = request.second
            precondition(code != grant.failingCode, "the counter fails on the code its grant names")

            // An answer nobody waits for any more is dropped: the asker is gone, not the counter.
            try? await answerSender.send(code + 1)
        }
    }
}
