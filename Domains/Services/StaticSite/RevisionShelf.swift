import SiteFormat
import Store
import someOS

/// The published revisions the server reads: the newest, and at most one before it that responses still use.
///
/// Each revision takes one of the few sessions the storage domain keeps, however many responses come from it.
/// Every request asks for the number of the newest revision, which opens no session. So nothing has to tell the
/// server of an update, and it misses none when either domain starts again.
actor RevisionShelf {
    /// How long responses may go on from a revision once another took its place: a slow client must not keep the
    /// next one from being opened.
    private static let retirementNanoseconds: UInt64 = 30_000_000_000

    /// Where the right comes from at each life of the storage domain.
    private let rights: SiteRights

    /// The pages manifests are read into.
    private let allowance: PageAllowance

    /// What the one task that looks for the newest revision holds: no two open it.
    private let baton: Baton

    /// The right at the current life; nil when there is none.
    private var store: SiteStore?

    /// How many rights came.
    private var rightCount = 0

    /// The revision that requests get.
    private var current: SiteRevision?

    /// The one before, while responses still use it.
    private var previous: SiteRevision?

    /// When responses from ``previous`` must have ended.
    private var previousEnd: ClockInstant?

    /// The shelf for the store that the rights from `rights` lead to.
    init(rights: consuming SiteRights, allowance: consuming PageAllowance) throws(ChannelError) {
        self.rights = rights
        self.allowance = allowance
        baton = try Baton()
    }

    // MARK: - The right to the store

    /// Waits for the first right, so that the first request finds it.
    func start() async {
        await receiveRight()
    }

    /// Takes each right that comes in place of the last, until no other will.
    func follow() async {
        while await receiveRight() {}

        forget()
    }

    #if SITE_TEST
        /// Whether the storage domain refuses every change the server may ask for.
        func refusesChanges() async -> Bool {
            guard let store else { return false }
            return await store.refusesChanges()
        }
    #endif

    /// Waits for the next right. Returns false when none will come.
    @discardableResult
    private func receiveRight() async -> Bool {
        guard let right = try? await rights.receive() else {
            return false
        }

        forget()
        rightCount += 1
        store = try? SiteStore(right)
        return true
    }

    /// Lets go of what the last life of the storage domain served: its sessions ended with it.
    private func forget() {
        store = nil
        current = nil
        previous = nil
    }

    // MARK: - Revisions

    /// Where the response to a request that came at `now` is to come from.
    func newest(at now: ClockInstant) async -> SiteSource {
        guard await baton.take() else {
            return .unavailable
        }

        let source = await find(at: now)
        baton.giveBack()
        return source
    }

    /// Whether a response from `revision` may go on at `now`.
    func mayRead(_ revision: SiteRevision, at now: ClockInstant) -> Bool {
        guard revision === previous, let previousEnd else {
            return true
        }

        return now < previousEnd
    }

    /// Lets the revision before go when no response uses it any more. For a response that just ended.
    func tidy() {
        if isKnownUniquelyReferenced(&previous) {
            previous = nil
        }
    }

    /// ``newest(at:)``, for the one task with the baton.
    private func find(at now: ClockInstant) async -> SiteSource {
        guard let store else {
            return .unavailable
        }

        let count = rightCount

        do throws(StoreError) {
            guard let number = try await store.store.revision(before: .max) else {
                return .builtIn
            }

            if let current, current.snapshot.revision == number {
                return .published(current)
            }

            tidy()

            // Both sessions are taken: the revision in place goes on until the one before is let go.
            guard previous == nil else {
                return current.map { .published($0) } ?? .unavailable
            }

            let snapshot = try await store.store.snapshot()
            let key = Key<SiteManifest>(SiteManifest.entryName)

            guard let manifest = try await snapshot.read(key, using: allowance), count == rightCount else {
                return .unavailable
            }

            let opened = SiteRevision(snapshot, holding: manifest)
            replaceCurrent(with: opened, at: now)
            return .published(opened)
        } catch {
            return .unavailable
        }
    }

    /// Puts `opened` in place of the current revision at `now`, which stays while responses use it.
    private func replaceCurrent(with opened: SiteRevision, at now: ClockInstant) {
        if !isKnownUniquelyReferenced(&current) {
            previous = current
            previousEnd = now.advanced(byNanoseconds: Self.retirementNanoseconds)
        }

        current = opened
    }
}
