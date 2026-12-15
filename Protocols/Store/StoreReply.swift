import SwiftOS

/// The answer to a ``StoreRequest``: the session, when it opened one.
public struct StoreReply: ~Copyable, Transferable {
    /// How it went.
    public let result: StoreResult

    /// The revision the session is on, or the one that was asked about; 0 when there is none: nothing was
    /// ever committed to the collection, or nothing is kept before.
    public let revision: UInt64

    /// Where the session's requests go: the right to what the session reaches. Nil unless the result is
    /// ``StoreResult/done``. The client takes it out.
    public var session: Sender<SessionRequest>?

    /// The answer that a session on `revision` is open, its requests going to `session`.
    public init(openedOn revision: UInt64, _ session: consuming Sender<SessionRequest>) {
        result = .done
        self.revision = revision
        self.session = consume session
    }

    /// The answer that the revision asked about is `revision`; nil when there is none.
    public init(found revision: UInt64?) {
        result = .done
        self.revision = revision ?? 0
        session = nil
    }

    /// The answer that no session was opened, as `result` says.
    public init(refusing result: StoreResult) {
        self.result = result
        revision = 0
        session = nil
    }

    /// An answer carries the capability of its session.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { reply, visit in
            Sender<SessionRequest>?.transferWitness.visitSlots(reply.session, visit)
        }
    }
}
