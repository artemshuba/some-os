import Store
import StoreFormat
import someOS

/// A second client of the storage domain, with the right to read the author's collection and no other.
///
/// It reads the author's document through a snapshot of its own and through one the author sent it, and
/// is refused everything its right does not say: a transaction, a change asked by hand, and a page of
/// the author's diary, whose digest it works out itself. Once the author has committed two revisions more
/// and ended, both snapshots still show what they did, and the right to the collection reaches each
/// revision by its number.
public enum Reader: DomainProgram {
    public static let name: StaticString = "reader"

    /// The pages of its allowance: the largest object it reads takes three, and it holds one at a time.
    public static let allowancePages = 4

    /// What the author's diary says, guessed to the letter (`Tests/Guest/Domains/Author/Author.swift`).
    private static let guessedText = "Nobody but me can read this."

    public static func run(_ grant: borrowing ReaderGrant) async {
        guard let sent = try? await grant.snapshots.receive() else {
            await grant.console.write("was sent no snapshot: the author is gone")
            return
        }

        do throws(StoreError) {
            let opened = try await open(from: grant.stores)
            let document = try await readBoth(opened.snapshot, sent, grant)
            await tryToChange(opened, grant)
            try await guess(through: opened, sent, grant)

            // The author makes its other commits now, and ends, which closes the channel.
            try? await grant.readings.send(sent.revision)
            while (try? await grant.snapshots.receive()) != nil {}

            try await readAgain(opened, sent, expecting: document, grant)
        } catch {
            await grant.console.write(
                error == .closed ? "lost its store: the storage domain is gone" : "its store refused it")
        }
    }

    /// The right to the author's collection, from `stores`, that a storage domain still serves.
    ///
    /// - Throws: ``StoreError/closed`` when none does, and what opening a snapshot throws.
    private static func open(
        from stores: borrowing Receiver<Sender<StoreRequest>>
    ) async throws(StoreError) -> OpenedStore {
        while let right = try? await stores.receive() {
            guard let requests = try? right.duplicate() else {
                throw .outOfResources
            }

            let store = Store(right)

            do throws(StoreError) {
                let snapshot = try await store.snapshot()
                return OpenedStore(store: store, requests: requests, snapshot: snapshot)
            } catch {
                // A life that ended before the reader came to it; the next has a right of its own.
                guard error == .closed else {
                    throw error
                }
            }
        }

        throw .closed
    }

    /// Reads the author's document through `own` and `sent`, which must show the same, and returns it.
    private static func readBoth(
        _ own: borrowing Snapshot, _ sent: borrowing Snapshot, _ grant: borrowing ReaderGrant
    ) async throws(StoreError) -> Document? {
        let document = try await own.read(Keys.welcome, using: grant.allowance)
        let sentDocument = try await sent.read(Keys.welcome, using: grant.allowance)

        guard let document, document == sentDocument, own.revision == sent.revision else {
            await grant.console.write("found other things in its snapshot and in the one it was sent")
            return nil
        }

        let text = try await own.read(document.text, using: grant.allowance)
        let isWhole = try await sent.read(document.text, using: grant.allowance) == text

        await grant.console.write(
            isWhole
                ? "read edition \(document.edition) by its own right, and the same through a snapshot the author sent"
                : "read two texts of one document")
        return document
    }

    /// Asks for a transaction through `opened`, and then for each change by hand, none of which a right
    /// to read gives.
    private static func tryToChange(_ opened: borrowing OpenedStore, _ grant: borrowing ReaderGrant) async {
        var refusal: StoreError?

        do throws(StoreError) {
            _ = try await opened.store.begin()
        } catch {
            refusal = error
        }

        guard let session = await HandmadeSession(on: opened.requests) else {
            await grant.console.write("could not open a session by hand")
            return
        }

        // A transaction starts from the newest revision, never from one the request names.
        let older = await HandmadeSession.open(.write, revision: 1, on: opened.requests)?.result
        var everyWasRefused = refusal == .readOnly && older == .refused

        for operation in [SessionOperation.put, .set, .remove, .restore, .commit] {
            let result = await session.ask(operation, name: Keys.welcome.name)
            everyWasRefused = everyWasRefused && result == .readOnly
        }

        await grant.console.write(
            everyWasRefused
                ? "was refused a transaction, and every change it asked for by hand"
                : "was let change what it may only read")
    }

    /// Asks for a page of the author's diary by its digest, through `opened`, `sent`, and by hand: the
    /// store holds the page, and nothing the reader has the right to leads to it.
    private static func guess(
        through opened: borrowing OpenedStore, _ sent: borrowing Snapshot, _ grant: borrowing ReaderGrant
    ) async throws(StoreError) {
        guard let guessed = try? ObjectID(of: Passage(guessedText)), let pages = try? grant.allowance.take(pages: 1),
            let session = await HandmadeSession(on: opened.requests)
        else {
            throw .outOfResources
        }

        let byHand = await session.ask(.read, digest: guessed.digest, buffer: pages)
        let ownRefusal = await refusal(of: guessed, in: opened.snapshot, grant)
        let sentRefusal = await refusal(of: guessed, in: sent, grant)

        await grant.console.write(
            byHand == .notReached && ownRefusal == .notReached && sentRefusal == .notReached
                ? "was refused a page of the diary the author keeps, though it worked out its digest"
                : "read a page of the diary the author keeps, by its digest")
    }

    /// Why `object` was not read through `snapshot`; nil when it was.
    private static func refusal(
        of object: ObjectID<Passage>, in snapshot: borrowing Snapshot, _ grant: borrowing ReaderGrant
    ) async -> StoreError? {
        do throws(StoreError) {
            _ = try await snapshot.read(object, using: grant.allowance)
            return nil
        } catch {
            return error
        }
    }

    /// Reads what the snapshots of `opened` and `sent` show once the author has committed and ended,
    /// which must be `document`, as its draft too. The next revision, found by its number, has no draft,
    /// and one more came after it.
    private static func readAgain(
        _ opened: borrowing OpenedStore, _ sent: borrowing Snapshot, expecting document: Document?,
        _ grant: borrowing ReaderGrant
    ) async throws(StoreError) {
        let newest = try await opened.store.snapshot()
        let next = try await opened.store.snapshot(revision: sent.revision + 1)
        let nextDraft = try await next.read(Keys.draft, using: grant.allowance)
        let ownDraft = try await opened.snapshot.read(Keys.draft, using: grant.allowance)
        let sentDraft = try await sent.read(Keys.draft, using: grant.allowance)
        let isUnchanged = document != nil && ownDraft == document && sentDraft == document

        await grant.console.write(
            isUnchanged && next.revision == sent.revision + 1 && nextDraft == nil
                && newest.revision == next.revision + 1
                ? "still read revision \(sent.revision) through both snapshots after two more and the end of the author, and the next by its number"
                : "found its snapshots changed, or the later commits missing")
    }
}
