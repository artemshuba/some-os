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
        var unanswered: ProgramRequest?

        // A right to the store ends with the storage domain's life. The next life brings another.
        while let right = try? await grant.stores.receive() {
            unanswered = await serve(grant, from: Store(right), startingWith: unanswered.take())

            guard unanswered != nil else {
                return
            }
        }

        await refuseEach(of: grant, startingWith: unanswered.take())
    }

    /// Answers `first`, when there is one, and then what the session asks, from `store`. Returns nil once the session
    /// asks no more, and the question that found no storage domain when `store` ended before.
    private static func serve(
        _ grant: borrowing ProgramsGrant, from store: consuming Store, startingWith first: consuming ProgramRequest?
    ) async -> ProgramRequest? {
        var shelf = ProgramShelf()
        var next = first

        while true {
            if next == nil {
                next = try? await grant.requests.receive()
            }

            guard let request = next.take() else {
                return nil
            }

            do throws(StoreError) {
                let reply = try await shelf.answer(request.query, from: store, using: grant.allowance)

                // Nobody may wait for it any more. The answer, and an image in it, is dropped then.
                try? await request.reply.send(reply)
            } catch {
                return request
            }
        }
    }

    /// Tells the session, for `first`, when there is one, and for whatever else it asks, that there is no store.
    private static func refuseEach(
        of grant: borrowing ProgramsGrant, startingWith first: consuming ProgramRequest?
    ) async {
        var next = first

        while true {
            if next == nil {
                next = try? await grant.requests.receive()
            }

            guard let request = next.take() else {
                return
            }

            try? await request.reply.send(ProgramReply(refusing: .noStore))
        }
    }
}
