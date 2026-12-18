import Store
import StoreFormat
import someOS

/// A client that takes all a store gives: it reaches every limit of the storage domain, and requires
/// that each is an error it gets, and never the storage domain's end.
///
/// Only a kernel built with `SELFTEST_STORAGE_LIMITS` starts it, on a store of its own over a whole disk,
/// which has room for it all: what a full one does is the churner's to find (`Tests/Guest/Domains/Churner`).
/// `Tests/Boot/check-store.py` knows what it commits.
public enum Hoarder: DomainProgram {
    public static let name: StaticString = "hoarder"

    /// The pages of its allowance: the largest object.
    public static let allowancePages = 16

    /// How many sessions the storage domain keeps at once (`StorageService.maximumSessionCount`).
    private static let sessionLimit = 4

    /// How many objects it shows one session (`SessionState.maximumKnownCount`).
    private static let shownLimit = 256

    /// How many names one transaction changes (`SessionEntries.maximumChangedNameCount`).
    private static let changeLimit = 512

    /// How many times it drops a session and opens another at once.
    private static let turnoverCount = 64

    public static func run(_ grant: borrowing HoarderGrant) async {
        do throws(StoreError) {
            let store = try await right(from: grant.stores[0])
            let second = try await right(from: grant.stores[1])
            let third = try await right(from: grant.stores[2])
            let fourth = try await right(from: grant.stores[3])

            try await storeLargest(in: store, grant)
            try await fillTransaction(of: store, grant)
            try await growCollection(of: store, grant)
            try await askAgainstItsPolicy(try await right(from: grant.contraryStores), grant)
            try await fillSessions(of: store, grant)
            try await fillEveryTransaction(of: store, second, third, fourth, grant)
        } catch {
            await grant.console.write("was refused what is within the limits")
        }
    }

    /// The right to one collection, from `stores`.
    private static func right(
        from stores: borrowing Receiver<Sender<StoreRequest>>
    ) async throws(StoreError) -> Store {
        guard let right = try? await stores.receive() else {
            throw .closed
        }

        return Store(right)
    }

    /// The entry `number` of a collection.
    private static func entry(_ number: Int) throws(StoreError) -> Key<Note> {
        guard let name = StoreName("entry \(number)") else {
            throw .refused
        }

        return Key(name)
    }

    /// The name a store gives the note `number`.
    private static func objectID(ofNote number: Int) throws(StoreError) -> ObjectID<Note> {
        guard let objectID = try? ObjectID(of: Note(number)) else {
            throw .tooLarge
        }

        return objectID
    }

    /// Writes `reached` when `isReached` is true, and otherwise that the limit of `what` is elsewhere.
    private static func report(
        _ isReached: Bool, _ reached: String, else what: String, _ grant: borrowing HoarderGrant
    ) async {
        await grant.console.write(isReached ? reached : "found another limit than it expected: \(what)")
    }

    // MARK: - One object

    /// Stores an object of the most bytes and one of the most links, and is refused one more of each.
    private static func storeLargest(
        in store: borrowing Store, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) {
        let byteLimit = StoreGeometry.maximumObjectByteCount
        let linkLimit = ObjectHeader.maximumLinkCount
        var transaction = try await store.begin()
        let note = try await transaction.put(Note(0), using: grant.allowance)

        _ = try await transaction.put(Bulk(objectByteCount: byteLimit), using: grant.allowance)
        _ = try await transaction.put(Bulk(linkCount: linkLimit, to: note), using: grant.allowance)
        let byteRefusal = await refusal(of: Bulk(objectByteCount: byteLimit + 1), in: &transaction, grant)
        let linkRefusal = await refusal(of: Bulk(linkCount: linkLimit + 1, to: note), in: &transaction, grant)

        await report(
            byteRefusal == .tooLarge && linkRefusal == .tooLarge,
            "stored an object of \(byteLimit) bytes and one of \(linkLimit) links, and was refused one more of each",
            else: "the size of an object", grant)
    }

    /// Why `value` was not stored in `transaction`; nil when it was.
    private static func refusal<Value: StoredValue>(
        of value: Value, in transaction: inout Transaction, _ grant: borrowing HoarderGrant
    ) async -> StoreError? {
        do throws(StoreError) {
            _ = try await transaction.put(value, using: grant.allowance)
            return nil
        } catch {
            return error
        }
    }

    // MARK: - One transaction and one collection

    /// Commits a transaction that is shown as many notes and changes as many names as one may, and is
    /// refused one more of each, and another transaction beside it.
    private static func fillTransaction(
        of store: borrowing Store, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) {
        var transaction = try await store.begin()
        let isFull = try await fill(&transaction, grant)
        let isAlone = await refusalOfTransaction(on: store) == .busy
        let revision = try await transaction.commit().revision

        await report(
            isFull && isAlone && revision == 1,
            "committed \(changeLimit) entries for the \(shownLimit) objects one session is shown, and was refused one more of each, and a second transaction",
            else: "the objects a session is shown, or the names it changes", grant)
    }

    /// Why `store` began no transaction; nil when it did.
    private static func refusalOfTransaction(on store: borrowing Store) async -> StoreError? {
        do throws(StoreError) {
            _ = try await store.begin()
            return nil
        } catch {
            return error
        }
    }

    /// Stores as many notes in `transaction` as it may be shown, and has as many names stand for them as it
    /// may change; returns whether it was refused one more of each, and could still change the same again.
    private static func fill(
        _ transaction: inout Transaction, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) -> Bool {
        var notes: [ObjectID<Note>] = []

        for number in 0..<shownLimit {
            notes.append(try await transaction.put(Note(number), using: grant.allowance))
        }

        let shownRefusal = await refusal(of: Note(shownLimit), in: &transaction, grant)

        for number in 0..<changeLimit {
            try await transaction.set(try entry(number), to: notes[number % notes.count])
        }

        let setRefusal = try await refusal(ofSetting: changeLimit, to: notes[0], in: &transaction)
        _ = try await transaction.put(Note(0), using: grant.allowance)
        try await transaction.set(try entry(0), to: notes[0])
        return shownRefusal == .tooMany && setRefusal == .tooMany
    }

    /// Why the entry `number` was not set to `note` in `transaction`; nil when it was.
    private static func refusal(
        ofSetting number: Int, to note: ObjectID<Note>, in transaction: inout Transaction
    ) async throws(StoreError) -> StoreError? {
        let key = try entry(number)

        do throws(StoreError) {
            try await transaction.set(key, to: note)
            return nil
        } catch {
            return error
        }
    }

    /// Makes the collection twice as large as one transaction could, with names that share one note; removes
    /// them all in the next; and goes back to the larger one in a third, which forgets what it had changed
    /// before that, and not what it was shown.
    private static func growCollection(
        of store: borrowing Store, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) {
        let added = changeLimit..<2 * changeLimit
        let note = try objectID(ofNote: 0)
        var growth = try await store.begin()
        let shared = try await growth.read(try entry(0), using: grant.allowance)

        for number in added {
            try await growth.set(try entry(number), to: note)
        }

        let grown = try await growth.commit()
        let last = try await grown.read(try entry(added.upperBound - 1), using: grant.allowance)
        var removal = try await store.begin()

        for number in added {
            try await removal.remove(try entry(number))
        }

        let goneBefore = try await removal.read(try entry(added.lowerBound), using: grant.allowance)
        let removed = try await removal.commit()
        let gone = try await removed.read(try entry(added.upperBound - 1), using: grant.allowance)
        let kept = try await removed.read(try entry(added.lowerBound - 1), using: grant.allowance)

        var way = try await store.begin()
        _ = try await way.read(try entry(1), using: grant.allowance)
        try await way.set(try entry(added.upperBound), to: try objectID(ofNote: 1))
        try await way.restore(revision: grown.revision)
        let forgotten = try await way.read(try entry(added.upperBound), using: grant.allowance)
        try await way.set(try entry(0), to: try objectID(ofNote: 1))

        let back = try await way.commit()
        let changed = try await back.read(try entry(0), using: grant.allowance)
        let again = try await back.read(try entry(added.upperBound - 1), using: grant.allowance)
        let isGrown =
            shared == Note(0) && last == shared && goneBefore == nil && gone == nil && kept == Note(shownLimit - 1)

        await report(
            isGrown && forgotten == nil && changed == Note(1) && again == shared && back.revision == 4,
            "grew the collection to \(added.upperBound) entries, removed \(added.count) at once, and went back with an object it was shown before",
            else: "the entries of a collection", grant)
    }

    // MARK: - The collection's policy

    /// Asks `store`, the right to a collection that keeps its history which says that it keeps none, for a
    /// transaction, which must be refused, and for a snapshot.
    private static func askAgainstItsPolicy(
        _ store: borrowing Store, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) {
        let refusal = await refusalOfTransaction(on: store)
        let newest = try await store.snapshot().revision
        let before = try await store.revision(before: newest)
        let first = try await store.revision(before: 1)

        await report(
            refusal == .refused && before == newest - 1 && first == nil,
            "was refused a transaction by a right that says its collection keeps no history, and read it by that",
            else: "the policy of a collection", grant)
    }

    // MARK: - Sessions

    /// Opens as many sessions as there may be, and is refused one more; then drops one and opens another at
    /// once, again and again, and must never be refused.
    private static func fillSessions(
        of store: borrowing Store, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) {
        let first = try await store.snapshot()
        let second = try await store.snapshot()
        let third = try await store.snapshot()
        var last = try await store.snapshot()
        let isRefused = await isRefusedSession(of: store)

        for _ in 0..<turnoverCount {
            guard let allowance = try? grant.allowance.duplicate() else {
                throw .outOfResources
            }

            // The storage domain still works on the read when it is asked for the next session.
            await PendingRead(last, using: allowance).runCancelled(try entry(0))
            last = try await store.snapshot()
        }

        let areSame = [second.revision, third.revision, last.revision].allSatisfy { $0 == first.revision }

        await report(
            isRefused && areSame,
            "opened \(sessionLimit) sessions and was refused one more, and \(turnoverCount) times dropped one and opened the next at once",
            else: "the sessions at once", grant)
    }

    /// Whether `store` refuses one more session, as one too many.
    private static func isRefusedSession(of store: borrowing Store) async -> Bool {
        do throws(StoreError) {
            _ = try await store.snapshot()
            return false
        } catch {
            return error == .tooMany
        }
    }

    // MARK: - Everything

    /// Fills a transaction on each of the four collections, as many as there may be sessions, has every name they
    /// change stand for a large value, and commits them: the first while the others are still full, the most
    /// memory the storage domain is asked for.
    private static func fillEveryTransaction(
        of store: borrowing Store, _ second: borrowing Store, _ third: borrowing Store, _ fourth: borrowing Store,
        _ grant: borrowing HoarderGrant
    ) async throws(StoreError) {
        var transaction = try await store.begin()
        var secondTransaction = try await second.begin()
        var thirdTransaction = try await third.begin()
        var fourthTransaction = try await fourth.begin()
        let base = transaction.base
        var areFull = try await fill(&transaction, grant)
        areFull = try await fill(&secondTransaction, grant) && areFull
        areFull = try await fill(&thirdTransaction, grant) && areFull
        areFull = try await fill(&fourthTransaction, grant) && areFull
        try await enlarge(&transaction, of: store, grant)
        try await enlarge(&secondTransaction, of: second, grant)
        try await enlarge(&thirdTransaction, of: third, grant)
        try await enlarge(&fourthTransaction, of: fourth, grant)
        let isRefused = await isRefusedSession(of: store)

        let committed = try await transaction.commit()
        let revisions = [
            try await secondTransaction.commit().revision, try await thirdTransaction.commit().revision,
            try await fourthTransaction.commit().revision,
        ]

        await report(
            areFull && isRefused && committed.revision == base + 1 && revisions == [1, 1, 1],
            "filled \(sessionLimit) transactions on as many collections at once, with large values too, was refused a session more, and committed them all",
            else: "everything at once", grant)
    }

    /// Has each name that `transaction` changes stand for a large value of one byte, written twice, in place of
    /// its note: the storage domain keeps the pieces' tree of each for it. What the first write stored goes while
    /// it keeps them all, as the disk has no room for both; it waits for that.
    private static func enlarge(
        _ transaction: inout Transaction, of store: borrowing Store, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) {
        for _ in 0..<2 {
            for number in 0..<changeLimit {
                try await write(number, in: &transaction, of: store, grant)
            }
        }
    }

    /// Has the entry `number` stand for a large value of one byte, its number's lowest, in `transaction`, and
    /// waits for room where that is refused.
    private static func write(
        _ number: Int, in transaction: inout Transaction, of store: borrowing Store,
        _ grant: borrowing HoarderGrant
    ) async throws(StoreError) {
        let key = LargeKey(try entry(number).name)

        while true {
            guard var pages = try? grant.allowance.take(pages: 1) else {
                throw .outOfResources
            }

            pages.withMutableBytes { $0[0] = UInt8(truncatingIfNeeded: number) }

            do throws(StoreError) {
                try await transaction.write(key, at: 0, count: 1, from: pages)
                return
            } catch {
                switch error {
                case .wrongSchema: try await transaction.remove(key)
                case .reclaiming(let ticket): try await store.waitForSpace(ticket)
                default: throw error
                }
            }
        }
    }
}
