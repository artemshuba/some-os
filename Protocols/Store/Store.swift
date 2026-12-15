import SwiftOS

/// The right to one collection of a store: to read it, or to read and change it, as whoever made the
/// right chose.
///
/// Its channel is the right itself. Which collection it is, the holder cannot say and need not know.
public struct Store: ~Copyable, Sendable {
    /// Where the client asks for sessions.
    private let requests: Sender<StoreRequest>

    /// The collection whose storage domain takes requests on `requests`.
    public init(_ requests: consuming Sender<StoreRequest>) {
        self.requests = requests
    }

    /// The newest revision, to read.
    ///
    /// - Throws: ``StoreError/tooMany`` when the storage domain has as many sessions as it keeps.
    public func snapshot() async throws(StoreError) -> Snapshot {
        var reply = try await open(for: .read)

        guard let session = reply.session.take() else {
            throw .closed
        }

        return Snapshot(of: reply.revision, through: Session(session))
    }

    /// A transaction on top of the newest revision.
    ///
    /// When the collection's last transaction was dropped, or cancelled in its commit, this waits until
    /// it is over.
    ///
    /// - Throws: ``StoreError/busy`` while another is open on the collection, ``StoreError/readOnly``
    ///   without the right to change it, and ``StoreError/tooMany`` as ``snapshot()``.
    public func begin() async throws(StoreError) -> Transaction {
        var reply = try await open(for: .write)

        guard let session = reply.session.take() else {
            throw .closed
        }

        return Transaction(from: reply.revision, through: Session(session))
    }

    /// Asks for a session for `access`, and returns the answer when there is one.
    private func open(for access: StoreAccess) async throws(StoreError) -> StoreReply {
        let reply: StoreReply

        do throws(ChannelError) {
            let answers = try makeChannel(of: StoreReply.self, capacity: Session.answerCapacity)
            try await requests.send(StoreRequest(access, replyingOn: answers.first))
            reply = try await answers.second.receive()
        } catch {
            throw StoreError(error)
        }

        if let refusal = StoreError(reply.result) {
            throw refusal
        }

        return reply
    }
}
