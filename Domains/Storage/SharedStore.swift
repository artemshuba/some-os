import StoreFormat

/// The store's engine, for every session to use in turn.
///
/// An actor lets another task in wherever one waits, as here for the disk, and neither a write nor a
/// commit may be split so. So whoever uses the engine takes it out of the actor and gives it back after,
/// and the others wait meanwhile.
actor SharedStore {
    /// The engine; nil while a task uses it.
    private var engine: StoreEngine<DiskMedium>?

    /// What is told when a commit begins and ends.
    private let watch: CommitWatch

    /// The tasks waiting for their turn.
    private var turnstile = Turnstile()

    /// Shares `engine`, whose commits `watch` follows.
    init(_ engine: consuming StoreEngine<DiskMedium>, watchedBy watch: CommitWatch) {
        self.engine = consume engine
        self.watch = watch
    }

    // MARK: - Collections

    /// The newest revision of the collection `name`; nil when nothing was ever committed to it.
    func head(of name: StoreName) async throws(StoreFailure) -> CollectionRow? {
        let engine = try await take()

        do throws(StoreFailure) {
            let head = try await engine.head(of: name)
            giveBack(engine)
            return head
        } catch {
            giveBack(engine)
            throw error
        }
    }

    /// Revision `revision` of the collection `name`; nil for revision 0, the empty one before its first
    /// commit.
    func revision(_ revision: UInt64, of name: StoreName) async throws(StoreFailure) -> HistoryRow? {
        let engine = try await take()

        do throws(StoreFailure) {
            let found = try await engine.revision(revision, of: name)
            giveBack(engine)
            return found
        } catch {
            giveBack(engine)
            throw error
        }
    }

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
    /// when `keepsHistory` is true.
    ///
    /// - Throws: ``StoreFailure/ended`` when nobody knows whether it was done; what committing throws
    ///   otherwise, and the collection is then as it was.
    func commit(
        _ edits: EntryEdits,
        onto entries: StoredLink?,
        of name: StoreName,
        keepsHistory: Bool
    ) async throws(StoreFailure) -> CollectionRow {
        var engine = try await take()

        do throws(StoreFailure) {
            await watch.begin()
            let committed = try await engine.commit(edits, onto: entries, of: name, keepsHistory: keepsHistory)
            await watch.reach(.beforeAnswer)
            giveBack(engine)
            return committed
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

    /// Stores `object`, whose writer was shown `known`.
    ///
    /// - Throws: ``StoreFailure/ended`` as ``commit(_:onto:of:keepsHistory:)``: what is stored may have the
    ///   store publish the blocks it took.
    func put(
        _ object: consuming ClientObject<DiskBuffer>,
        knowing known: KnownObjects
    ) async throws(StoreFailure) -> StoredObject<DiskBuffer> {
        var engine = try await take()

        do throws(StoreFailure) {
            let stored = try await engine.put(object, knowing: known)
            giveBack(engine)
            return stored
        } catch {
            let hasEnded = engine.hasEnded
            giveBack(engine)
            throw hasEnded ? .ended : error
        }
    }

    // MARK: - Taking turns

    /// The engine, once nobody else uses it. The caller gives it back with ``giveBack(_:)``.
    ///
    /// - Throws: ``StoreFailure/medium`` when the task was cancelled while it waited, or the domain has
    ///   no capability left to wait with.
    private func take() async throws(StoreFailure) -> StoreEngine<DiskMedium> {
        while true {
            if let taken = engine.take() {
                return taken
            }

            guard let barrier = try? turnstile.join(), await Turnstile.wait(for: barrier) else {
                throw .medium
            }
        }
    }

    /// Gives back the engine ``take()`` gave, for the next to use.
    private func giveBack(_ engine: consuming StoreEngine<DiskMedium>) {
        self.engine = consume engine
        turnstile.wakeAll()
    }
}
