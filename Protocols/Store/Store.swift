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
        try await openSnapshot(of: nil)
    }

    /// Revision `revision`, to read: the right to a collection is the right to its history. Revision 0 is
    /// the empty collection before its first commit.
    ///
    /// - Throws: ``StoreError/noSuchRevision`` when the collection did not come to it, and
    ///   ``StoreError/tooMany`` as ``snapshot()``.
    public func snapshot(revision: UInt64) async throws(StoreError) -> Snapshot {
        try await openSnapshot(of: revision)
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

    /// A snapshot of `revision`, the newest when that is nil.
    private func openSnapshot(of revision: UInt64?) async throws(StoreError) -> Snapshot {
        var reply = try await open(for: .read, revision: revision)

        guard let session = reply.session.take() else {
            throw .closed
        }

        return Snapshot(of: reply.revision, through: Session(session))
    }

    /// Asks for a session for `access`, on `revision` when that is given, and returns the answer when
    /// there is one.
    private func open(for access: StoreAccess, revision: UInt64? = nil) async throws(StoreError) -> StoreReply {
        let reply: StoreReply

        do throws(ChannelError) {
            let answers = try makeChannel(of: StoreReply.self, capacity: Session.answerCapacity)
            try await requests.send(StoreRequest(access, revision: revision, replyingOn: answers.first))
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
