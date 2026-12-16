import Store
import StoreFormat
import SwiftOS

/// A client whose values are larger than any object: films of 17 MB, which it writes, changes, cuts off and
/// renames through one session, a run of bytes at a time, with pages for three such runs.
///
/// It makes one commit each time it is started, and requires that the store then holds it once and whole,
/// wherever the storage domain ended. ``Film`` says what each commit is.
///
/// Only a kernel built with `SELFTEST_LARGE_VALUES` starts it, on a store of its own over a small disk.
/// `Tests/Boot/check-store.py` knows what it leaves.
public enum Streamer: DomainProgram {
    public static let name: StaticString = "streamer"

    /// The pages of its allowance: a run to write, one that a cancelled call still has, and one to read.
    public static let allowancePages = 48

    public static func run(_ grant: borrowing StreamerGrant) async {
        var target: UInt64?

        while let reel = await reel(from: grant) {
            do throws(StoreError) {
                let newest = try await reel.store.snapshot().revision
                let goal = target ?? newest + 1
                target = goal

                if newest < goal {
                    try await commit(goal, to: reel, grant)
                }

                let snapshot = try await reel.store.snapshot()
                let isRight = try await reel.isWhole(snapshot) && snapshot.revision == goal
                await grant.console.write(
                    isRight ? "found its commit once, and every byte of it" : "found something else than it committed")
                return
            } catch {
                switch error {
                case .closed, .outcomeUnknown:
                    await grant.console.write("lost the storage domain, and goes on with the next")
                case .full:
                    await grant.console.write("found no room where some can be made")
                    return
                default:
                    await grant.console.write("was refused what it may do")
                    return
                }
            }
        }

        await grant.console.write("lost its store: the storage domain is gone")
    }

    /// The collection whose right comes next; nil when no life of the storage domain comes.
    private static func reel(from grant: borrowing StreamerGrant) async -> Reel? {
        guard let right = try? await grant.stores.receive(), let allowance = try? grant.allowance.duplicate() else {
            return nil
        }

        return Reel(right, using: allowance)
    }

    /// Makes the commit that gives the revision `goal`, after what else there is to try with a film of its kind.
    private static func commit(
        _ goal: UInt64, to reel: Reel, _ grant: borrowing StreamerGrant
    ) async throws(StoreError) {
        let film = Film(of: goal)

        guard film.isCut else {
            let isRehearsed = try await reel.rehearse()
            await grant.console.write(
                isRehearsed
                    ? "wrote over what it had not committed, more than the disk holds, and dropped it"
                    : "read something else than it wrote last")

            try await reel.shoot(film)
            await grant.console.write("committed a film of \(Film.byteCount) bytes, written through one session")
            return
        }

        let before = try await reel.store.snapshot()
        let isRefused = try await Misuse(of: reel).isRefused()
        await grant.console.write(
            isRefused ? "was refused what a large value has not" : "was served what it may not ask")

        let shot = Film(number: film.number, isCut: false)
        let goesBack = try await reel.goesBack(to: shot)
        await grant.console.write(
            goesBack ? "changed the film, went back, and found it as it was" : "went back, and found another film")

        let write = CancelledWrite(over: shot, in: try await reel.store.begin(), of: reel)
        await grant.console.write(
            try await write.run()
                ? "gave a write up, which was done whole or not at all" : "found a write half done")

        let isRight = try await reel.cut(film)
        let isKept = try await reel.isWhole(before)
        await grant.console.write(
            isRight && isKept
                ? "changed, cut and renamed the film in one commit, and a snapshot kept it as it was"
                : "found another film after its changes")
    }
}
