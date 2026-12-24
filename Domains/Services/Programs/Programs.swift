import ProgramLibrary
import Store
import someOS

/// The programs domain: it finds the programs installed on the data disk, and gives a session their images.
///
/// It reads one collection of the store and changes nothing. An image leaves it only when its size and its digest
/// are the ones the disk's list has, in pages the session then owns. It decides about bytes, never about who may
/// run them: that is the session's (`ShellRights`).
///
/// It answers one question at a time, and lives as long as the session asks. When the storage domain ends in a
/// fault, the question in hand goes to its next life.
public enum Programs: DomainProgram {
    public static let name: StaticString = "programs"

    /// How many images may be on their way at once: one for each command that a line may join. All of a line's are
    /// fetched before its first box starts, so with fewer a line could wait for itself.
    private static let imageCount = 4

    /// The pages of the largest image: ``InstalledProgram/maximumImageByteCount``.
    private static let imagePageCount = 64

    /// The pages that a run of an image, or the list of programs, is read into.
    private static let transferPageCount = 16

    /// The pages of its allowance: a limit, of which only what is in use is taken.
    public static var allowancePages: Int { imageCount * imagePageCount + transferPageCount }

    /// 512 KiB: the longest list has about 500 programs, of some 250 bytes each. While a new list replaces the old
    /// one, there are two.
    public static let heapPageCount = 128

    public static func run(_ grant: borrowing ProgramsGrant) async {
        guard let rights = try? await grant.storage.receive(), let watch = try? StoreWatch(rights: rights) else {
            return
        }

        await withDiscardingTaskGroup { group in
            group.addTask { await watch.follow() }

            var shelf = ProgramShelf()

            while let request = try? await grant.requests.receive() {
                let reply = await answer(request.query, from: watch, with: &shelf, using: grant.allowance)

                // Nobody may wait for it any more. The answer, and an image in it, is dropped then.
                try? await request.reply.send(reply)
            }

            group.cancelAll()
        }
    }

    /// Answers `query` from the newest life of the storage domain that `watch` knows, and from the next when that one
    /// ends meanwhile. Once none will come, there is no store.
    private static func answer(
        _ query: ProgramQuery, from watch: StoreWatch, with shelf: inout ProgramShelf,
        using allowance: borrowing PageAllowance
    ) async -> ProgramReply {
        var tried = 0

        while let life = await watch.life(after: tried) {
            do throws(StoreError) {
                return try await shelf.answer(query, from: life.store, using: allowance)
            } catch {
                tried = life.number
            }
        }

        return ProgramReply(refusing: .noStore)
    }
}
