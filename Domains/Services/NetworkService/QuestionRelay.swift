import NetworkLink
import someOS

/// Passes the questions of the service's owner on to the main task. The service goes on without them.
final class QuestionRelay: Sendable {
    private let questions: Receiver<Bool>
    private let events: Sender<NetworkEvent>

    init(_ questions: consuming Receiver<Bool>, _ events: borrowing Sender<NetworkEvent>) throws(ChannelError) {
        self.questions = questions
        self.events = try events.duplicate()
    }

    /// Runs until nobody asks any more.
    func listen() async {
        while (try? await questions.receive()) != nil {
            guard (try? await events.send(NetworkEventKind.question.event())) != nil else {
                return
            }
        }
    }
}
