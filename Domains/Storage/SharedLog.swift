import StoreFormat

/// The store's log, for every session to use in turn.
///
/// An actor lets another task in wherever one waits, as here for the disk, and neither an append nor a
/// commit may be split so. So whoever uses the log takes it out of the actor and gives it back after,
/// and the others wait meanwhile.
actor SharedLog {
    /// The log; nil while a task uses it.
    private var log: StoreLog<DiskMedium>?

    /// What is told when a commit begins and ends.
    private let watch: CommitWatch

    /// The tasks waiting for their turn.
    private var turnstile = Turnstile()

    /// Shares `log`, whose commits `watch` follows.
    init(_ log: consuming StoreLog<DiskMedium>, watchedBy watch: CommitWatch) {
        self.log = consume log
        self.watch = watch
    }

    /// Revision `revision` of the collection `name`, the newest when that is not given; nil when it is the
    /// empty one before the first commit.
    func collection(_ name: StoreName, revision: UInt64? = nil) async throws(StoreFailure) -> StoreCollection? {
        let log = try await take()

        do throws(StoreFailure) {
            let collection: StoreCollection?

            if let revision {
                collection = try await log.collection(name, revision: revision)
            } else {
                collection = try await log.collection(name)
            }

            giveBack(log)
            return collection
        } catch {
            giveBack(log)
            throw error
        }
    }

    /// How many blocks the object of `digest` takes; nil when the store has none.
    func blockCount(of digest: Digest) async throws(StoreFailure) -> Int? {
        let log = try await take()
        let blockCount = log.blockCount(of: digest)
        giveBack(log)
        return blockCount
    }

    /// Reads the object of `digest` into `buffer`, as large as the object.
    func read(_ digest: Digest, into buffer: consuming DiskBuffer) async throws(StoreFailure) -> DiskBuffer {
        let log = try await take()

        do throws(StoreFailure) {
            let filled = try await log.read(digest, into: buffer)
            giveBack(log)
            return filled
        } catch {
            giveBack(log)
            throw error
        }
    }

    /// Stores the object in `buffer`.
    func append(_ buffer: consuming DiskBuffer) async throws(StoreFailure) -> AppendedObject<DiskBuffer> {
        var log = try await take()

        do throws(StoreFailure) {
            let appended = try await log.append(buffer)
            giveBack(log)
            return appended
        } catch {
            giveBack(log)
            throw error
        }
    }

    /// Makes `entries` the next revision of the collection `name`.
    ///
    /// - Throws: ``StoreFailure/ended`` when nobody knows whether it was done; what committing throws
    ///   otherwise, and the collection is then as it was.
    func commit(_ entries: Directory, to name: StoreName) async throws(StoreFailure) -> StoreCollection {
        var log = try await take()

        do throws(StoreFailure) {
            await watch.begin()
            let collection = try await log.commit(entries, to: name)
            await watch.reach(.beforeAnswer)
            giveBack(log)
            return collection
        } catch {
            let hasEnded = log.hasEnded
            giveBack(log)
            throw hasEnded ? .ended : error
        }
    }

    /// The log, once nobody else uses it. The caller gives it back with ``giveBack(_:)``.
    ///
    /// - Throws: ``StoreFailure/medium`` when the task was cancelled while it waited, or the domain has
    ///   no capability left to wait with.
    private func take() async throws(StoreFailure) -> StoreLog<DiskMedium> {
        while true {
            if let taken = log.take() {
                return taken
            }

            guard let barrier = try? turnstile.join(), await Turnstile.wait(for: barrier) else {
                throw .medium
            }
        }
    }

    /// Gives back the log ``take()`` gave, for the next to use.
    private func giveBack(_ log: consuming StoreLog<DiskMedium>) {
        self.log = consume log
        turnstile.wakeAll()
    }
}
