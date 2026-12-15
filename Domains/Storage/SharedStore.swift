import Store
import StoreFormat
import SwiftOS

/// The store's engine, for every session to use in turn, and for the task that makes room in it beside them.
///
/// An actor lets another task in wherever one waits, as here for the disk, and neither a write nor a
/// commit may be split so. So whoever uses the engine takes it out of the actor and gives it back after,
/// and the others wait meanwhile. Making room takes it for one short step at a time, and a session that
/// waits then comes before the next step.
actor SharedStore {
    /// The engine; nil while a task uses it.
    private var engine: StoreEngine<DiskMedium>?

    /// What is told when a commit begins and ends.
    private let watch: CommitWatch

    /// The tasks waiting for their turn.
    private var turnstile = Turnstile()

    /// The task that makes room, while there is none to make.
    private var bell = Turnstile()

    /// When room is made, and who waits for it.
    private var housekeeping: Housekeeping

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
        var engine = try await take()

        do throws(StoreFailure) {
            let opened = try await Self.find(revision, of: name, keepingHistory: policy, in: engine)
            let hold = SessionHold(on: opened.entries, in: &engine, after: housekeeping.changeCount)
            giveBack(engine)
            return OpenedRevision(number: opened.number, entries: opened.entries, hold: hold)
        } catch {
            giveBack(engine)
            throw error
        }
    }

    /// The entries of the revision `revision` of the collection `name`, which the session with `hold` reads
    /// from now on. It keeps `before`, the ones it read, when that is given.
    func move(
        _ hold: SessionHold, to revision: UInt64, of name: StoreName, keeping before: StoredLink?
    ) async throws(StoreFailure) -> OpenedRevision {
        var engine = try await take()

        do throws(StoreFailure) {
            let entries = try await engine.revision(revision, of: name)?.entries
            var hold = hold
            hold.move(to: entries, keeping: before, in: &engine)
            giveBack(engine)
            return OpenedRevision(number: revision, entries: entries, hold: hold)
        } catch {
            giveBack(engine)
            throw error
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
        let engine = try await take()

        do throws(StoreFailure) {
            let found = try await engine.revision(before: revision, of: name)
            giveBack(engine)
            return found
        } catch {
            giveBack(engine)
            throw error
        }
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
        var engine = try await take()

        do throws(StoreFailure) {
            await watch.begin()
            let committed = try await engine.commit(edits, onto: entries, of: name, keepsHistory: keepsHistory)
            await watch.reach(.beforeAnswer)
            var hold = hold
            hold.move(to: committed.entries, keeping: before, in: &engine)
            housekeeping.noteCommit()
            giveBack(engine)
            return OpenedRevision(number: committed.revision, entries: committed.entries, hold: hold)
        } catch {
            let hasEnded = engine.hasEnded
            giveBack(engine)
            throw hasEnded ? .ended : error
        }
    }

    // MARK: - Values

    /// What the entry `name` stands for in `entries`, a revision's; nil when there is no such entry.
    func value(of name: StoreName, in entries: StoredLink?) async throws(StoreFailure) -> StoredLink? {
        let engine = try await take()

        do throws(StoreFailure) {
            let found = try await engine.value(of: name, in: entries)
            giveBack(engine)
            return found
        } catch {
            giveBack(engine)
            throw error
        }
    }

    /// Reads the object that `link` names into `buffer`, as large as the object.
    func read(_ link: StoredLink, into buffer: consuming DiskBuffer) async throws(StoreFailure) -> ReadObject<
        DiskBuffer
    > {
        let engine = try await take()

        do throws(StoreFailure) {
            let read = try await engine.read(link, into: buffer)
            giveBack(engine)
            return read
        } catch {
            giveBack(engine)
            throw error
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
        var engine = try await take()

        do throws(StoreFailure) {
            let stored = try await engine.put(object, knowing: known)
            hold.keep(stored.link, in: &engine)
            housekeeping.noteStoring()
            giveBack(engine)
            return stored
        } catch {
            let hasEnded = engine.hasEnded
            giveBack(engine)
            throw hasEnded ? .ended : error
        }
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
            await answer(housekeeping.stop(error))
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

        await answer(housekeeping.end(outcome, failure: failure))
    }

    /// Tells each of `settled`, who waited, what came of it.
    private func answer(_ settled: [(SpaceWaiter, StoreResult)]) async {
        for (waiter, result) in settled {
            await waiter.answer(result)
        }
    }

    // MARK: - Taking turns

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

    /// The engine, for one step of making room: after a step, a session that waits comes first.
    private func takeForHousekeeping() async throws(StoreFailure) -> StoreEngine<DiskMedium> {
        while true {
            if !isSessionsTurn || waitingCount == 0, let taken = engine.take() {
                return taken
            }

            try await wait(for: try? turnstile.join())
        }
    }

    /// Waits until `barrier` closes.
    ///
    /// - Throws: ``StoreFailure/medium`` as ``take()``; `barrier` is nil when there was no capability for it.
    private func wait(for barrier: consuming Receiver<Bool>?) async throws(StoreFailure) {
        guard let barrier = barrier.take(), await Turnstile.wait(for: barrier) else {
            throw .medium
        }
    }

    /// Gives back the engine ``take()`` gave, for the next to use, and has a cycle begin when it is time to.
    private func giveBack(_ engine: consuming StoreEngine<DiskMedium>) {
        if engine.needsReclaiming && !engine.hasEnded && !isClosing && housekeeping.begin() {
            bell.wakeAll()
        }

        put(back: engine)
    }

    /// Gives back the engine that a step of making room had.
    private func giveBackFromHousekeeping(_ engine: consuming StoreEngine<DiskMedium>) {
        isSessionsTurn = waitingCount > 0
        put(back: engine)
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
