import Store
import StoreFormat
import SwiftOS

/// A client that takes all a store gives: it reaches every limit of the storage domain, and requires
/// that each is an error it gets, and never the storage domain's end.
///
/// Only a kernel built with `SELFTEST_STORAGE_LIMITS` starts it, on a store of its own, as large as a
/// store may be. It leaves that store full, with one commit.
public enum Hoarder: DomainProgram {
    public static let name: StaticString = "hoarder"

    /// The pages of its allowance: the largest object.
    public static let allowancePages = 16

    /// How many sessions the storage domain keeps at once (`StorageService.maximumSessionCount`).
    private static let sessionLimit = 4

    /// How many objects it shows one session (`SessionState.maximumAdmittedCount`).
    private static let shownLimit = 256

    /// How many times it drops a session and opens another at once.
    private static let turnoverCount = 64

    public static func run(_ grant: borrowing HoarderGrant) async {
        guard let right = try? await grant.stores.receive() else {
            await grant.console.write("was given no store")
            return
        }

        let store = Store(right)

        do throws(StoreError) {
            try await storeLargest(in: store, grant)
            let snapshot = try await fillCollection(of: store, grant)
            try await fillSessions(of: store, beside: snapshot, grant)
            try await fillLog(of: store, grant)
            try await holdEverything(of: store, beside: snapshot, grant)
        } catch {
            await grant.console.write("was refused what is within the limits")
        }
    }

    /// The entry `number` of the collection.
    private static func entry(_ number: Int) throws(StoreError) -> Key<Note> {
        guard let name = StoreName("entry \(number)") else {
            throw .refused
        }

        return Key(name)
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

    // MARK: - One session and one collection

    /// Commits a collection of as many entries as one may have, for as many notes as one session is
    /// shown, and is refused one more of each.
    private static func fillCollection(
        of store: borrowing Store, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) -> Snapshot {
        let entryLimit = Directory.maximumEntryCount
        var transaction = try await store.begin()
        var notes: [ObjectID<Note>] = []

        for number in 0..<shownLimit {
            notes.append(try await transaction.put(Note(number), using: grant.allowance))
        }

        let shownRefusal = await refusal(of: Note(shownLimit), in: &transaction, grant)

        for number in 0..<entryLimit {
            try await transaction.set(try entry(number), to: notes[number % notes.count])
        }

        var entryRefusal: StoreError?

        do throws(StoreError) {
            try await transaction.set(try entry(entryLimit), to: notes[0])
        } catch {
            entryRefusal = error
        }

        let snapshot = try await transaction.commit()

        await report(
            shownRefusal == .tooMany && entryRefusal == .tooMany && snapshot.revision == 1,
            "committed \(entryLimit) entries for the \(shownLimit) objects one session is shown, and was refused one more of each",
            else: "the objects of a session, or the entries of a collection", grant)
        return snapshot
    }

    // MARK: - Sessions

    /// Opens as many sessions as there may be beside `snapshot`, and is refused one more; then drops one
    /// and opens another at once, again and again, and must never be refused.
    private static func fillSessions(
        of store: borrowing Store, beside snapshot: borrowing Snapshot, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) {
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

        let areSame = [second.revision, third.revision, last.revision].allSatisfy { $0 == snapshot.revision }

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

    // MARK: - The log

    /// Stores notes until the store has no room, and is then refused a commit too, which must change
    /// nothing; a note the store holds needs no room.
    private static func fillLog(
        of store: borrowing Store, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) {
        var number = shownLimit
        var isFull = false

        while !isFull {
            // A session is shown only so many notes: the next stores the rest.
            var transaction = try await store.begin()

            for _ in 0..<shownLimit where !isFull {
                let refusal = await refusal(of: Note(number), in: &transaction, grant)
                isFull = refusal == .full

                guard isFull || refusal == nil else {
                    throw .refused
                }

                number += 1
            }
        }

        let commitRefusal = try await refusalOfCommit(to: store, grant)
        let next = try await store.begin()

        await report(
            commitRefusal == .full && next.base == 1,
            "filled the store, was refused a note and a commit more, and its last commit stands",
            else: "the room of the store", grant)
    }

    /// Why a commit to the full `store` was refused, whose value the store already holds; nil when it was
    /// not.
    private static func refusalOfCommit(
        to store: borrowing Store, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) -> StoreError? {
        var transaction = try await store.begin()
        let held = try await transaction.put(Note(1), using: grant.allowance)
        try await transaction.set(try entry(0), to: held)

        do throws(StoreError) {
            _ = try await transaction.commit()
            return nil
        } catch {
            return error
        }
    }

    // MARK: - Everything

    /// Holds as many sessions as there may be, each shown as many notes as it may be, on the full store:
    /// and then asks for a commit, the most memory the storage domain is ever asked for.
    private static func holdEverything(
        of store: borrowing Store, beside snapshot: borrowing Snapshot, _ grant: borrowing HoarderGrant
    ) async throws(StoreError) {
        let second = try await store.snapshot()
        let third = try await store.snapshot()
        var transaction = try await store.begin()
        var areRight = true

        for number in 0..<shownLimit {
            let key = try entry(number)
            let note = Note(number)
            let first = try await snapshot.read(key, using: grant.allowance)
            areRight = try await second.read(key, using: grant.allowance) == note && first == note && areRight
            areRight = try await third.read(key, using: grant.allowance) == note && areRight
            _ = try await transaction.put(note, using: grant.allowance)
        }

        let isRefused = await isRefusedSession(of: store)
        let shownRefusal = await refusal(of: Note(shownLimit), in: &transaction, grant)
        var commitRefusal: StoreError?

        do throws(StoreError) {
            _ = try await transaction.commit()
        } catch {
            commitRefusal = error
        }

        await report(
            areRight && isRefused && shownRefusal == .tooMany && commitRefusal == .full,
            "held \(sessionLimit) sessions, each shown \(shownLimit) objects of the full store, and was refused a commit",
            else: "everything at once", grant)
    }
}
