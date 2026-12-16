import StoreFormat
import SwiftOS

/// The right to have the whole store read and checked: what a ``Store`` is not, and cannot give.
///
/// Its channel is the right itself. It leads to no collection and no value, and what comes back says how much was
/// read and which blocks are bad, and nothing of what lies in them.
public struct StoreInspector: ~Copyable, Sendable {
    /// How many answers a request's channel holds: its one.
    private static let answerCapacity = 1

    /// Where the inspector asks.
    private let requests: Sender<InspectionRequest>

    /// The inspector whose storage domain takes requests on `requests`.
    public init(_ requests: consuming Sender<InspectionRequest>) {
        self.requests = requests
    }

    /// Has the storage domain read all of the store beside its clients: both copies of everything that has two, and
    /// every value. A copy that is not whole is written again from the other one.
    ///
    /// A scrub gives way to making room, for which clients may wait: its report then says that it is not complete,
    /// and asking again starts from the beginning. Cancelling the task ends the scrub.
    ///
    /// - Throws: ``StoreError/unavailable`` when the disk does nothing any more, ``StoreError/damaged`` when it does
    ///   not keep what the scrub notes for itself, ``StoreError/closed`` and ``StoreError/cancelled``.
    public func scrub() async throws(StoreError) -> ScrubReport {
        let reply: InspectionReply

        do throws(ChannelError) {
            let answers = try makeChannel(of: InspectionReply.self, capacity: Self.answerCapacity)
            let wish = try makeChannel(of: Bool.self, capacity: Self.answerCapacity)
            let wisher = wish.first
            try await requests.send(InspectionRequest(replyingOn: answers.first, whileWished: wish.second))
            reply = try await answers.second.receive()
            _ = consume wisher
        } catch {
            throw StoreError(error)
        }

        if let refusal = StoreError(reply.result) {
            throw refusal
        }

        return reply.report
    }
}
