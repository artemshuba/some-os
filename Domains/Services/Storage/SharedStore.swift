import Store
import StoreFormat
import someOS

/// The store's engine, for every session to use in turn, and for the task that makes room in it beside them.
///
/// An actor lets another task in wherever one waits, as here for the disk, and neither a write nor a
/// commit may be split so. So whoever uses the engine takes it out of the actor and gives it back after,
/// and the others wait meanwhile. Making room takes it for one short step at a time, and a session that
/// waits then comes before the next step.
actor SharedStore {
    /// The tasks waiting for their turn, or for a cycle or a scrub to end.
    var turnstile = Turnstile()

    /// When room is made, and who waits for it.
    private(set) var housekeeping: Housekeeping

    /// Whether a scrub is under way, or about to begin.
    var isScrubbing = false

    /// The engine; nil while a task uses it.
    private var engine: StoreEngine<DiskMedium>?

    /// What is told when a commit begins and ends, and when a large value is read.
    let watch: CommitWatch

    /// The task that makes room, while there is none to make.
    private var bell = Turnstile()

    /// How many sessions' tasks wait for their turn.
    private var waitingCount = 0

    /// Whether the last turn was the one's that makes room, and somebody waited.
    private var isSessionsTurn = false

    /// Whether the last client left: no cycle begins any more.
    private var isClosing = false

    /// What ended sessions kept while another task had the engine, to let go when it comes back.
    private var endedHolds: [SessionHold] = []

    /// What making room came to so far.
    var report: HousekeepingReport { housekeeping.report }

    /// Shares `engine`, whose commits `watch` follows.
    init(_ engine: consuming StoreEngine<DiskMedium>, watchedBy watch: CommitWatch) {
        var housekeeping = Housekeeping(
            poolBlockCount: engine.poolBlockCount, freeBlockCount: engine.freeBlockCount)

        if engine.needsReclaiming {
            _ = housekeeping.begin()
        }

        self.housekeeping = housekeeping
        self.engine = consume engine
        self.watch = watch
    }

    // MARK: - Sessions

    /// Opens the revision `revision` of the collection `name`, the newest when that is nil, for a session,
    /// which then keeps it. `policy` is what a session that writes says of the collection's history.
    ///
    /// - Throws: ``StoreFailure/noSuchRevision``; ``StoreFailure/otherPolicy`` when the collection was made to
    ///   keep its history and `policy` says it does not, or the other way round.
    func open(
        _ revision: UInt64?, of name: StoreName, keepingHistory policy: Bool?
    ) async throws(StoreFailure) -> OpenedRevision {
        try await use { engine throws(StoreFailure) in
            let opened = try await Self.find(revision, of: name, keepingHistory: policy, in: engine)
            let hold = SessionHold(on: opened.entries, in: &engine, after: self.housekeeping.changeCount)
            return OpenedRevision(number: opened.number, entries: opened.entries, hold: hold)
        }
    }

    /// The entries of the revision `revision` of the collection `name`, which the session with `hold` reads
    /// from now on. It keeps `before`, the ones it read, when that is given.
    func move(
        _ hold: SessionHold, to revision: UInt64, of name: StoreName, keeping before: StoredLink?
    ) async throws(StoreFailure) -> OpenedRevision {
        try await use { engine throws(StoreFailure) in
            let entries = try await engine.revision(revision, of: name)?.entries
            var hold = hold
            hold.move(to: entries, keeping: before, in: &engine)
            self.housekeeping.noteReplacing()
            return OpenedRevision(number: revision, entries: entries, hold: hold)
        }
    }

    /// Lets go of what a session kept with `hold`, now or as soon as the engine is back.
    func end(_ hold: SessionHold) {
        housekeeping.noteEnd(of: hold)

        guard var engine = engine.take() else {
            endedHolds.append(hold)
            return
        }

        hold.end(in: &engine)
        self.engine = consume engine
    }

    /// The number and the entries of the revision that ``open(_:of:keepingHistory:)`` is asked for.
    private static func find(
        _ revision: UInt64?, of name: StoreName, keepingHistory policy: Bool?,
        in engine: borrowing StoreEngine<DiskMedium>
    ) async throws(StoreFailure) -> (number: UInt64, entries: StoredLink?) {
        if let revision {
            return (revision, try await engine.revision(revision, of: name)?.entries)
        }

        let head = try await engine.head(of: name)

        if let policy, let head, head.keepsHistory != policy {
            throw .otherPolicy
        }

        return (head?.revision ?? 0, head?.entries)
    }

    // MARK: - Collections

    /// The newest revision of the collection `name` before `revision`; nil when none is kept.
    func revision(before revision: UInt64, of name: StoreName) async throws(StoreFailure) -> UInt64? {
        try await use { engine throws(StoreFailure) in try await engine.revision(before: revision, of: name) }
    }

    /// Makes `entries` with `edits` the next revision of the collection `name`, which keeps its older ones
    /// when `keepsHistory` is true. The session with `hold` reads that from now on, and keeps `before` too,
    /// when that is given.
    ///
    /// - Throws: ``StoreFailure/ended`` when nobody knows whether it was done; what committing throws
    ///   otherwise, and the collection is then as it was.
    func commit(
        _ edits: EntryEdits,
        onto entries: StoredLink?,
        of name: StoreName,
        keepsHistory: Bool,
        in hold: SessionHold,
        keeping before: StoredLink?
    ) async throws(StoreFailure) -> OpenedRevision {
        try await use { engine throws(StoreFailure) in
            await self.watch.begin()
            let committed = try await engine.commit(edits, onto: entries, of: name, keepsHistory: keepsHistory)
            await self.watch.reach(.beforeAnswer)
            var hold = hold
            hold.move(to: committed.entries, keeping: before, in: &engine)
            self.housekeeping.noteCommit()
            return OpenedRevision(number: committed.revision, entries: committed.entries, hold: hold)
        }
    }

    // MARK: - Values

    /// What the entry `name` stands for in `entries`, a revision's; nil when there is no such entry.
    func value(of name: StoreName, in entries: StoredLink?) async throws(StoreFailure) -> StoredLink? {
        try await use { engine throws(StoreFailure) in try await engine.value(of: name, in: entries) }
    }

    /// Reads the object that `link` names into `buffer`, as large as the object.
    func read(_ link: StoredLink, into buffer: consuming DiskBuffer) async throws(StoreFailure) -> ReadObject<
        DiskBuffer
    > {
        try await use(with: buffer) { engine, buffer throws(StoreFailure) in
            try await engine.read(link, into: buffer)
        }
    }

    /// Stores `object`, whose writer was shown `known`, for the session with `hold`, which keeps it.
    ///
    /// - Throws: ``StoreFailure/ended`` as ``commit(_:onto:of:keepsHistory:in:keeping:)``: what is stored may have the
    ///   store publish the blocks it took.
    func put(
        _ object: consuming ClientObject<DiskBuffer>,
        knowing known: KnownObjects,
        in hold: SessionHold
    ) async throws(StoreFailure) -> StoredObject<DiskBuffer> {
        try await use(with: object) { engine, object throws(StoreFailure) in
            let stored = try await engine.put(object, knowing: known)
            hold.keep(stored.link, in: &engine)
            self.housekeeping.noteStoring()
            return stored
        }
    }

    /// Has the session with `hold` keep the large value `new`, which it made of `old`, in place of that one, or
    /// only let `old` go when `new` is nil. `engine` is the store's, which the caller has.
    func replace(
        _ old: LargeDraft, with new: LargeDraft?, in hold: SessionHold, _ engine: inout StoreEngine<DiskMedium>
    ) {
        hold.replace(old.value, with: new?.value, in: &engine)
        housekeeping.noteReplacing()
    }

    // MARK: - Making room

    /// Whether a client that was refused for want of `neededBlockCount` free blocks may wait for them: room is
    /// made now, or was since.
    func makesRoom(for neededBlockCount: Int) -> Bool {
        let mayWait = housekeeping.makesRoom(for: neededBlockCount)
        bell.wakeAll()
        return mayWait
    }

    /// Has `waiter` wait for the room it has a ticket for, or answers it when there is nothing to wait for.
    func wait(_ waiter: SpaceWaiter) async {
        let result = housekeeping.wait(waiter)
        bell.wakeAll()

        if let result {
            await waiter.answer(result)
        }
    }

    /// Makes room whenever it is time to, until ``close()``, one step at a time beside the sessions. The task
    /// of the domain's that calls it does nothing else.
    ///
    /// - Throws: ``StoreFailure/ended`` when a publication failed: the store takes nothing more from this life.
    ///   ``StoreFailure/medium`` when the task was cancelled, or the domain had no capability left for it to
    ///   wait with: no room is made any more, and whoever waited for some was told.
    func makeRoom() async throws(StoreFailure) {
        do throws(StoreFailure) {
            while housekeeping.isUnderWay || !isClosing {
                if housekeeping.isUnderWay {
                    try await runCycle()
                } else {
                    try await wait(for: try? bell.join())
                }
            }
        } catch {
            let settled = housekeeping.stop(error)
            turnstile.wakeAll()
            await answer(settled)
            throw error
        }
    }

    /// Has ``makeRoom()`` return, after the cycle that is under way: a domain whose lives are all shorter than
    /// a cycle would never finish one.
    func close() {
        isClosing = true
        bell.wakeAll()
    }

    /// Runs one cycle from its beginning to its end, and answers who waited for it.
    private func runCycle() async throws(StoreFailure) {
        var outcome: ReclaimOutcome?
        var failure: StoreFailure?
        var engine = try await takeForHousekeeping()
        engine.startReclaiming()
        giveBackFromHousekeeping(engine)

        while outcome == nil && failure == nil {
            var engine = try await takeForHousekeeping()
            await watch.takeTurn(isAwaited: housekeeping.isAwaited)

            do throws(StoreFailure) {
                outcome = try await engine.reclaim()
            } catch {
                failure = engine.hasEnded ? .ended : error
            }

            giveBackFromHousekeeping(engine)
        }

        if failure == .ended {
            throw .ended
        }

        let settled = housekeeping.end(outcome, failure: failure)
        turnstile.wakeAll()
        await answer(settled)
    }

    /// Tells each of `settled`, who waited, what came of it.
    private func answer(_ settled: [(SpaceWaiter, StoreResult)]) async {
        for (waiter, result) in settled {
            await waiter.answer(result)
        }
    }

    // MARK: - Taking turns

    /// Does `work` with the engine, once nobody else uses it, for a session.
    ///
    /// - Throws: ``StoreFailure/ended`` when the engine ended, whatever `work` throws then; what ``take()`` throws.
    func use<Result: ~Copyable>(
        _ work: (inout StoreEngine<DiskMedium>) async throws(StoreFailure) -> Result
    ) async throws(StoreFailure) -> Result {
        try await use(with: ()) { engine, _ throws(StoreFailure) in try await work(&engine) }
    }

    /// Does `work` with the engine, as ``use(_:)``, and with `input`, which it takes.
    func use<Input: ~Copyable & Sendable, Result: ~Copyable>(
        with input: consuming Input,
        _ work: (inout StoreEngine<DiskMedium>, consuming Input) async throws(StoreFailure) -> Result
    ) async throws(StoreFailure) -> Result {
        var engine = try await take()

        do throws(StoreFailure) {
            let result = try await work(&engine, input)
            giveBack(engine)
            return result
        } catch {
            throw giveBack(engine, after: error)
        }
    }

    /// The engine, for one step of making room or of a scrub: after a step, a session that waits comes first.
    func takeForHousekeeping() async throws(StoreFailure) -> StoreEngine<DiskMedium> {
        while true {
            if !isSessionsTurn || waitingCount == 0, let taken = engine.take() {
                return taken
            }

            try await wait(for: try? turnstile.join())
        }
    }

    /// Gives back the engine that ``takeForHousekeeping()`` gave.
    func giveBackFromHousekeeping(_ engine: consuming StoreEngine<DiskMedium>) {
        isSessionsTurn = waitingCount > 0
        put(back: engine)
    }

    /// Waits until `barrier` closes.
    ///
    /// - Throws: ``StoreFailure/medium`` as ``take()``; `barrier` is nil when there was no capability for it.
    func wait(for barrier: consuming Receiver<Bool>?) async throws(StoreFailure) {
        guard let barrier = barrier.take(), await Turnstile.wait(for: barrier) else {
            throw .medium
        }
    }

    /// The engine, once nobody else uses it, for a session. The caller gives it back with ``giveBack(_:)``.
    ///
    /// - Throws: ``StoreFailure/medium`` when the task was cancelled while it waited, or the domain has
    ///   no capability left to wait with.
    private func take() async throws(StoreFailure) -> StoreEngine<DiskMedium> {
        waitingCount += 1
        defer { waitingCount -= 1 }

        while true {
            if let taken = engine.take() {
                isSessionsTurn = false
                return taken
            }

            do throws(StoreFailure) {
                try await wait(for: try? turnstile.join())
            } catch {
                // Whoever lets this task go first must not wait for it.
                turnstile.wakeAll()
                throw error
            }
        }
    }

    /// Gives back the engine ``take()`` gave, for the next to use, and has a cycle begin when it is time to.
    private func giveBack(_ engine: consuming StoreEngine<DiskMedium>) {
        if engine.needsReclaiming && !engine.hasEnded && !isClosing && housekeeping.begin() {
            bell.wakeAll()
        }

        put(back: engine)
    }

    /// Gives back the engine that failed with `failure`, and returns what that is to whoever asked.
    private func giveBack(_ engine: consuming StoreEngine<DiskMedium>, after failure: StoreFailure) -> StoreFailure {
        let hasEnded = engine.hasEnded
        giveBack(engine)
        return hasEnded ? .ended : failure
    }

    /// Puts `engine` where the next finds it, without what ended sessions kept meanwhile, and wakes everybody.
    private func put(back engine: consuming StoreEngine<DiskMedium>) {
        for hold in endedHolds {
            hold.end(in: &engine)
        }

        endedHolds = []
        housekeeping.freeBlockCount = engine.freeBlockCount
        self.engine = consume engine
        turnstile.wakeAll()
    }
}
