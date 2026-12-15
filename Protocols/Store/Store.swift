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
    /// - Throws: ``StoreError/noSuchRevision`` when the collection did not come to it, or does not keep it,
    ///   and ``StoreError/tooMany`` as ``snapshot()``.
    public func snapshot(revision: UInt64) async throws(StoreError) -> Snapshot {
        try await openSnapshot(of: revision)
    }

    /// The newest revision before `revision` that the collection keeps; nil when there is none, which says
    /// nothing of revision 0, always there and empty.
    public func revision(before revision: UInt64) async throws(StoreError) -> UInt64? {
        let found = try await ask(for: .revisionBefore, revision: revision).revision
        return found > 0 ? found : nil
    }

    /// A transaction on top of the newest revision.
    ///
    /// When the collection's last transaction was dropped, or cancelled in its commit, this waits until
    /// it is over.
    ///
    /// - Throws: ``StoreError/busy`` while another is open on the collection, ``StoreError/readOnly``
    ///   without the right to change it, ``StoreError/refused`` when the right says of its history what its
    ///   first commit did not, and ``StoreError/tooMany`` as ``snapshot()``.
    public func begin() async throws(StoreError) -> Transaction {
        var reply = try await ask(for: .write)

        guard let session = reply.session.take() else {
            throw .closed
        }

        return Transaction(from: reply.revision, through: Session(session))
    }

    /// Waits until the storage domain is done making the room that `ticket`, from
    /// ``StoreError/reclaiming(_:)``, was given for. Returns at once when it is done already.
    ///
    /// The room is nobody's: another client may take it first, and what was refused may be refused again. When
    /// the transaction that was refused is over, there is room for all that it had stored, too.
    ///
    /// - Throws: ``StoreError/full`` when there is still too little room: the client may remove something, or
    ///   let a snapshot go that keeps old revisions, perhaps its own. ``StoreError/damaged`` and
    ///   ``StoreError/unavailable`` when no room could be made, and ``StoreError/tooMany`` when as many
    ///   clients wait as the storage domain keeps.
    public func waitForSpace(_ ticket: SpaceTicket) async throws(StoreError) {
        _ = try await ask { StoreRequest(waitingWith: ticket, replyingOn: $0) }
    }

    /// A snapshot of `revision`, the newest when that is nil.
    private func openSnapshot(of revision: UInt64?) async throws(StoreError) -> Snapshot {
        var reply = try await ask(for: .read, revision: revision)

        guard let session = reply.session.take() else {
            throw .closed
        }

        return Snapshot(of: reply.revision, through: Session(session))
    }

    /// Asks for `access`, of `revision` when that is given, and returns the answer when it is no refusal.
    private func ask(for access: StoreAccess, revision: UInt64? = nil) async throws(StoreError) -> StoreReply {
        try await ask { StoreRequest(access, revision: revision, replyingOn: $0) }
    }

    /// Sends the request that `request` makes to be answered on the sender it is given, and returns the
    /// answer when it is no refusal.
    private func ask(
        _ request: (consuming Sender<StoreReply>) -> StoreRequest
    ) async throws(StoreError) -> StoreReply {
        let reply: StoreReply

        do throws(ChannelError) {
            let answers = try makeChannel(of: StoreReply.self, capacity: Session.answerCapacity)
            try await requests.send(request(answers.first))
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
