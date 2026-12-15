import Store
import StoreFormat
import SwiftOS

/// A client of the storage domain: it keeps a document that outlives the boot.
///
/// Each boot it finds the last edition, commits the next one, and reads it back, while a snapshot it
/// opened before still shows what was there. When the storage domain ends in that commit, the author
/// learns from the next one whether it was done, and repeats it only if it was not. Then it ends a
/// transaction in each of the other ways: one it drops, after it was refused a second beside it, and one
/// whose commit is cancelled while it waits for its answer.
///
/// It keeps a diary in a second collection, which its transaction on the first cannot reach, though the
/// author knows the page's digest. Before its later commits it sends its snapshot to the reader, another
/// domain.
///
/// At the end it goes back to revision 1, the first edition, as a new revision; the next boot goes
/// forward again, from the edition this one left.
///
/// `Tests/Boot/check-store.py` checks the disk's image after the boot.
public enum Author: DomainProgram {
    public static let name: StaticString = "author"

    /// The pages of its allowance: its largest object takes three, and it holds one at a time.
    public static let allowancePages = 4

    /// The document's title.
    private static let title = "Welcome to SwiftOS"

    /// The line its text repeats.
    private static let textLine = "What is kept is named by its own bytes, and nothing kept is ever changed.\n"

    /// How often the text repeats it: enough for an object of several blocks.
    private static let textLineCount = 120

    /// What its diary says. The reader knows it to the letter (`Domains/Reader/Reader.swift`).
    private static let diaryText = "Nobody but me can read this."

    public static func run(_ grant: borrowing AuthorGrant) async {
        do throws(StoreError) {
            // The snapshot stays open on purpose: the commit ended its transaction, so others may begin.
            let settled = try await commitNextEdition(grant)
            let revision = settled.snapshot.revision
            let page = try await keepDiary(in: settled.diary, grant)
            try await dropTransaction(on: settled.store, at: revision, grant)
            try await reachForDiary(page, through: settled.store, grant)
            await show(settled.snapshot, grant)
            try await cancelCommit(on: settled.store, at: revision, grant)
            try await goBack(on: settled.store, grant)
        } catch {
            await grant.console.write(complaint(about: error))
        }
    }

    /// What the author says when `error` ends its work.
    private static func complaint(about error: StoreError) -> String {
        switch error {
        case .closed: "lost its store: the storage domain is gone"
        case .full: "found its store full: nothing in it is ever freed"
        default: "its store refused it"
        }
    }

    /// The right to one of the author's collections, from `stores`, at the next life of the storage domain.
    private static func right(
        from stores: borrowing Receiver<Sender<StoreRequest>>
    ) async throws(StoreError) -> Sender<StoreRequest> {
        do throws(ChannelError) {
            return try await stores.receive()
        } catch {
            throw .closed
        }
    }

    // MARK: - The commit

    /// Commits the next edition of the author's document to the store `grant` gives it the right to, once,
    /// however many storage domains that takes.
    ///
    /// A storage domain that ends in the commit leaves its outcome unknown. The next one tells, by the
    /// revision a new transaction starts from, whether there is anything left to commit.
    private static func commitNextEdition(
        _ grant: borrowing AuthorGrant
    ) async throws(StoreError) -> SettledCommit {
        var unknownBase: UInt64?

        while true {
            let store = Store(try await right(from: grant.stores))
            let diary = Store(try await right(from: grant.diaries))
            let transaction = try await store.begin()
            let before = try await store.snapshot()
            let last = try await lastEdition(in: store, newest: before, grant)

            if let unknownBase {
                let isDone = transaction.base > unknownBase
                await grant.console.write(
                    isDone
                        ? "found its commit done by the next storage domain, and does not repeat it"
                        : "found its commit not done by the next storage domain, and repeats it")

                if isDone {
                    return SettledCommit(store: store, diary: diary, snapshot: before)
                }
            } else {
                try await report(before, last, grant)
            }

            do throws(StoreError) {
                let committed = try await commitNextEdition(after: last, over: before, in: transaction, grant)
                return SettledCommit(store: store, diary: diary, snapshot: committed)
            } catch {
                guard case .outcomeUnknown(let base) = error else {
                    throw error
                }

                await grant.console.write("lost the storage domain in its commit, and waits for the next")
                unknownBase = base
            }
        }
    }

    /// The last edition there is: in `newest`, or in the revision before it, when a boot went back to the
    /// first edition in the newest. A boot that was cut short may have left either.
    private static func lastEdition(
        in store: borrowing Store, newest: borrowing Snapshot, _ grant: borrowing AuthorGrant
    ) async throws(StoreError) -> LastEdition? {
        guard let found = try await newest.read(Keys.welcome, using: grant.allowance) else {
            return nil
        }

        guard let revision = try await store.revision(before: newest.revision) else {
            return LastEdition(document: found, revision: newest.revision)
        }

        let before = try await store.snapshot(revision: revision)

        guard let older = try await before.read(Keys.welcome, using: grant.allowance), older.edition > found.edition
        else {
            return LastEdition(document: found, revision: newest.revision)
        }

        return LastEdition(document: older, revision: before.revision)
    }

    /// Says what `snapshot`, the newest, and `last` hold of the boots before.
    private static func report(
        _ snapshot: borrowing Snapshot, _ last: LastEdition?, _ grant: borrowing AuthorGrant
    ) async throws(StoreError) {
        guard let found = try await snapshot.read(Keys.welcome, using: grant.allowance) else {
            await grant.console.write("found no document of its own, and writes the first")
            return
        }

        if let last, last.revision != snapshot.revision {
            await grant.console.write(
                "found edition \(found.edition) of its document, which a boot went back to, and goes forward from edition \(last.document.edition)"
            )
            return
        }

        let isWhole = try await snapshot.read(found.text, using: grant.allowance) == text()
        await grant.console.write(
            isWhole
                ? "found edition \(found.edition) of its document, kept since the last boot"
                : "found its document, but not its text")
    }

    /// Commits the edition after `last` in `transaction`, which starts from the revision of `before`;
    /// checks what both snapshots show, and returns the one the commit gave.
    private static func commitNextEdition(
        after last: LastEdition?,
        over before: borrowing Snapshot,
        in transaction: consuming Transaction,
        _ grant: borrowing AuthorGrant
    ) async throws(StoreError) -> Snapshot {
        let found = try await before.read(Keys.welcome, using: grant.allowance)

        if let last, last.revision != before.revision {
            try await transaction.restore(revision: last.revision)
        }

        let restored = try await transaction.read(Keys.welcome, using: grant.allowance)
        let textID = try await transaction.put(text(), using: grant.allowance)
        let next = Document(title: title, edition: (restored?.edition ?? 0) + 1, text: textID)
        let nextID = try await transaction.put(next, using: grant.allowance)
        let isSameObject = try await transaction.put(next, using: grant.allowance) == nextID
        try await transaction.set(Keys.welcome, to: nextID)
        try await transaction.set(Keys.draft, to: nextID)

        let committed = try await transaction.commit()
        let after = try await committed.read(Keys.welcome, using: grant.allowance)
        let textAfter = try await committed.read(textID, using: grant.allowance)
        let stillBefore = try await before.read(Keys.welcome, using: grant.allowance)
        let isRight =
            isSameObject && restored == last?.document && after == next && textAfter == text() && stillBefore == found
            && committed.revision == before.revision + 1

        await grant.console.write(
            isRight
                ? "committed edition \(next.edition) as revision \(committed.revision) and read it back, and the snapshot opened before shows none of it"
                : "committed, but read something else")
        return committed
    }

    /// What the document says.
    private static func text() -> Passage {
        Passage(String(repeating: textLine, count: textLineCount))
    }

    // MARK: - The diary

    /// Commits the diary's page to `diary`, unless a boot before did, and returns the page's name.
    private static func keepDiary(
        in diary: borrowing Store, _ grant: borrowing AuthorGrant
    ) async throws(StoreError) -> ObjectID<Passage> {
        var transaction = try await diary.begin()
        let page = try await transaction.put(Passage(diaryText), using: grant.allowance)

        if try await transaction.read(Keys.page, using: grant.allowance) == nil {
            try await transaction.set(Keys.page, to: page)
            _ = try await transaction.commit()
        }

        return page
    }

    /// Tries to reach `page`, the diary's, from a transaction on `store`, the other collection: by a link
    /// to it, and as an entry. Tries to store an object that passes for the store's own, too.
    ///
    /// The author has the right to both collections, but each session only to its own.
    private static func reachForDiary(
        _ page: ObjectID<Passage>, through store: borrowing Store, _ grant: borrowing AuthorGrant
    ) async throws(StoreError) {
        var transaction = try await store.begin()
        let link = await refusal(ofLinkTo: page, in: &transaction, grant)
        var impostor: StoreError?
        var entry: StoreError?

        do throws(StoreError) {
            _ = try await transaction.put(Impostor(), using: grant.allowance)
        } catch {
            impostor = error
        }

        do throws(StoreError) {
            try await transaction.set(Key<Passage>("stolen"), to: page)
        } catch {
            entry = error
        }

        await grant.console.write(
            link == .notReached && entry == .notReached && impostor == .refused
                ? "was refused its diary from another collection, by a link and by an entry, and a type with a name of the store"
                : link == nil
                    ? "read its diary from another collection, through a link to it"
                    : "was not refused an entry for its diary, or a type with a name of the store")
    }

    /// Why `page` was not read in `transaction` through an object that links to it: reading an object
    /// gives the right to what it links to, so storing one must not. Nil when the page was read.
    private static func refusal(
        ofLinkTo page: ObjectID<Passage>, in transaction: inout Transaction, _ grant: borrowing AuthorGrant
    ) async -> StoreError? {
        do throws(StoreError) {
            let link = Document(title: title, edition: 0, text: page)
            let linkID = try await transaction.put(link, using: grant.allowance)
            let stored = try await transaction.read(linkID, using: grant.allowance)
            _ = try await transaction.read(stored.text, using: grant.allowance)
            return nil
        } catch {
            return error
        }
    }

    // MARK: - The reader

    /// Gives `snapshot` to the reader, and waits until it has read it or is gone.
    private static func show(_ snapshot: consuming Snapshot, _ grant: borrowing AuthorGrant) async {
        try? await grant.snapshots.send(snapshot)
        _ = try? await grant.readings.receive()
    }

    // MARK: - The other endings

    /// Drops a transaction with a change in it, and checks that the next starts from `revision` and has
    /// none of it.
    private static func dropTransaction(
        on store: borrowing Store, at revision: UInt64, _ grant: borrowing AuthorGrant
    ) async throws(StoreError) {
        let kept = try await changeAndDrop(on: store, grant)
        let next = try await store.begin()
        let isUnchanged = try await next.read(Keys.welcome, using: grant.allowance) == kept

        await grant.console.write(
            isUnchanged && next.base == revision
                ? "was refused a second transaction beside its first, dropped that, and the next began where it had"
                : "dropped a transaction, and the next began elsewhere")
    }

    /// Changes the document in a transaction that ends here, uncommitted, and beside which none may
    /// begin; returns the document as it was.
    private static func changeAndDrop(
        on store: borrowing Store, _ grant: borrowing AuthorGrant
    ) async throws(StoreError) -> Document? {
        var transaction = try await store.begin()
        let kept = try await transaction.read(Keys.welcome, using: grant.allowance)
        let scrap = try await transaction.put(Passage("Never committed."), using: grant.allowance)
        try await transaction.set(
            Keys.welcome, to: Document(title: title, edition: 0, text: scrap), using: grant.allowance)

        do throws(StoreError) {
            _ = try await store.begin()
        } catch {
            return error == .busy ? kept : nil
        }

        return nil
    }

    /// Commits the draft's removal with a task cancelled before its answer comes, and learns from the
    /// next transaction's base whether `revision` is still the newest.
    private static func cancelCommit(
        on store: borrowing Store, at revision: UInt64, _ grant: borrowing AuthorGrant
    ) async throws(StoreError) {
        var transaction = try await store.begin()
        try await transaction.remove(Keys.draft)

        guard let outcome = await PendingCommit(transaction).runCancelled() else {
            await grant.console.write("a commit it cancelled was answered")
            return
        }

        let next = try await store.begin()
        let isDone = next.base > revision
        let isAsItsBaseSays = try await (next.read(Keys.draft, using: grant.allowance) == nil) == isDone

        guard outcome == .outcomeUnknown(base: revision), isAsItsBaseSays else {
            await grant.console.write("a commit it cancelled left something else")
            return
        }

        await grant.console.write(
            "cancelled a commit on its way, and the base of the next transaction told that it "
                + (isDone ? "was done" : "was not done"))
    }

    // MARK: - History

    /// Goes back to revision 1 as a new revision, which must hold the first edition, and checks that the
    /// revision it leaves is still there. A revision the collection did not come to is refused.
    private static func goBack(
        on store: borrowing Store, _ grant: borrowing AuthorGrant
    ) async throws(StoreError) {
        var transaction = try await store.begin()
        let left = transaction.base
        let document = try await transaction.read(Keys.welcome, using: grant.allowance)
        let isRefused = await isRefusedRevision(left + 1, of: store, in: &transaction)

        try await transaction.restore(revision: 1)
        let back = try await transaction.commit()
        let first = try await back.read(Keys.welcome, using: grant.allowance)
        let draft = try await back.read(Keys.draft, using: grant.allowance)

        let behind = try await store.snapshot(revision: left)
        let isKept = try await behind.read(Keys.welcome, using: grant.allowance) == document
        let isRight = isRefused && isKept && first?.edition == 1 && draft == first && back.revision == left + 1

        await grant.console.write(
            isRight
                ? "went back to edition 1 as revision \(back.revision), and revision \(left) still holds edition \(document?.edition ?? 0)"
                : "went back, and found something else")
    }

    /// Whether `revision`, which the collection did not come to, is refused both to read from `store` and to
    /// restore in `transaction`.
    private static func isRefusedRevision(
        _ revision: UInt64, of store: borrowing Store, in transaction: inout Transaction
    ) async -> Bool {
        do throws(StoreError) {
            _ = try await store.snapshot(revision: revision)
            return false
        } catch {
            guard error == .noSuchRevision else {
                return false
            }
        }

        do throws(StoreError) {
            try await transaction.restore(revision: revision)
            return false
        } catch {
            return error == .noSuchRevision
        }
    }
}
