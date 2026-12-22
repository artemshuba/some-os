import ProgramLibrary
import someOS

/// One question to the programs domain whose answer may still come. Dropping it gives the answer up, with the image
/// that may be in it.
///
/// A class, so that a session can keep one in its state.
///
/// - Context: Thread, as kernel code.
final class ProgramInquiry {
    /// Where the answer comes.
    private let answers: Receiver<ProgramReply>

    /// The question answered on `answers`.
    init(_ answers: consuming Receiver<ProgramReply>) {
        self.answers = answers
    }

    /// The answer, once; nil while it is not there. A domain that ended with the question unanswered has no store
    /// to give anything from.
    func poll() -> ProgramReply? {
        // Asked first: an answer sent before the last sender went is still queued.
        let isAbandoned = answers.isAbandoned

        if let reply = answers.receiveWithoutWaiting() {
            return reply
        }

        return isAbandoned ? ProgramReply(refusing: .noStore) : nil
    }
}
