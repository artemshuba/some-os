import ProgramLibrary
import Support
import someOS

/// Where a session asks for installed programs. It says what can be found, and permits nothing.
///
/// A class: the owner of the programs domain, which closes it, and the session share one.
///
/// - Context: Thread, as kernel code.
final class ProgramSource {
    /// How many questions may wait. The session waits for one answer at a time, so more than one are only those it
    /// gave up on.
    static let requestCapacity = 4

    /// Where the questions go, until the source is closed.
    private var requests: Sender<ProgramRequest>?

    /// The source whose questions go to `requests`.
    init(_ requests: consuming Sender<ProgramRequest>) {
        self.requests = consume requests
    }

    /// Asks `query`, without waiting for the answer. When nobody takes questions, the answer is that there is no
    /// store.
    func ask(_ query: ProgramQuery) -> ProgramInquiry {
        let answers = DomainServices.makeChannel(
            of: ProgramReply.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: .kernel)

        // A question that is not taken drops its sender, which the inquiry sees.
        _ = requests?.sendWithoutWaiting(ProgramRequest(query, replyingOn: answers.first))
        return ProgramInquiry(answers.second)
    }

    /// Closes the source. The programs domain ends once it answered what was asked.
    func close() {
        requests = nil
    }
}
