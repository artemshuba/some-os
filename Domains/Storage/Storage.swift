import Store
import StoreFormat
import SwiftOS

/// The storage domain: it keeps a store on a run of the disk's blocks, and serves each client the one
/// collection the kernel gave it the right to.
///
/// It opens the store the disk holds, or formats blank blocks, and then serves every client until the
/// last lets go. The format and the order of writes that makes a commit durable are the `StoreFormat`
/// library's; who may see what is decided here (``StorageService``, ``SessionState``).
///
/// It keeps nothing a next life needs: whatever ends it, the next opens the store as the disk holds it.
/// A life the kernel asks to fault does so in its first commit (``StorageFault``).
public enum Storage: DomainProgram {
    public static let name: StaticString = "storage"

    /// The pages of its allowance: the largest object it reads at once, 16, and as much again for the
    /// collection and the root of a commit. Its clients' buffers are theirs.
    public static let allowancePages = 32

    /// 512 KiB: at every limit of the store at once, its index, its sessions and a commit take more than a
    /// domain's usual heap (`make test-storage-limits` prints how much).
    public static let heapPageCount = 128

    /// How many endings wait for the main task: the service sends one for each client, and one more.
    private static let endingCapacity = 8

    /// The blocks of a mebibyte, in which its line counts.
    private static let blocksPerMebibyte = 256

    public static func run(_ grant: borrowing StorageGrant) async {
        let watch = CommitWatch(for: grant.fault)
        let log: StoreLog<DiskMedium>

        do throws(StoreFailure) {
            log = try await StoreLog.open(try medium(of: grant, watchedBy: watch))
        } catch {
            await grant.console.write("opened no store: \(reason(of: error))")
            return
        }

        let mebibytes = grant.blockCount / blocksPerMebibyte
        await grant.console.write(
            log.commitCount == 0
                ? "opened an empty store of \(mebibytes) MiB"
                : "opened a store of \(mebibytes) MiB: \(log.objectCount) objects after \(log.commitCount) commits")

        do throws(ChannelError) {
            let endings = try makeChannel(of: StorageEnding.self, capacity: endingCapacity)
            let service = StorageService(of: SharedLog(log, watchedBy: watch), endings: endings.first)
            let finished = await serve(grant.clients, with: service, endings: endings.second)
            await grant.console.write(
                finished
                    ? "served its clients until they let go"
                    : "a commit failed on its way to the disk, so it ends: the next to open the store finds out")
        } catch {
            await grant.console.write("could not make its channels")
        }
    }

    /// The blocks `grant` gives the store, with commits that `watch` follows.
    private static func medium(
        of grant: borrowing StorageGrant, watchedBy watch: CommitWatch
    ) throws(StoreFailure) -> DiskMedium {
        guard let disk = try? grant.disk.duplicate(), let allowance = try? grant.allowance.duplicate() else {
            throw .medium
        }

        return DiskMedium(
            disk: disk, firstBlock: grant.firstBlock, blockCount: grant.blockCount, allowance: allowance,
            watchedBy: watch)
    }

    /// Serves every client of `clients` with `service` until the last has left; returns false when the
    /// store ended before, which ends every client's service with it.
    private static func serve(
        _ clients: borrowing Receiver<StoreClient>,
        with service: StorageService,
        endings: borrowing Receiver<StorageEnding>
    ) async -> Bool {
        await withDiscardingTaskGroup { group in
            var clientCount = 0

            while let client = try? await clients.receive() {
                let served = ServedClient(client)
                clientCount += 1
                group.addTask { await service.serve(served) }
            }

            while clientCount > 0 {
                guard let ending = try? await endings.receive(), ending == .clientLeft else {
                    group.cancelAll()
                    return false
                }

                clientCount -= 1
            }

            return true
        }
    }

    /// Why no store was opened, for the domain's line.
    private static func reason(of failure: StoreFailure) -> String {
        switch failure {
        case .notKept: "the disk does not keep what it is given"
        case .damaged(let block): "block \(block) is damaged, and is left as it is"
        case .unsupportedFormat: "its format is not one this domain knows, and is left as it is"
        case .notProvisioned: "it holds no store and is not marked as new, and is left as it is"
        case .otherExtent(let count): "its store was made for \(count) blocks, and is left as it is"
        case .tooSmall: "it was given too few blocks"
        case .medium, .full, .absent, .noSuchRevision, .otherPolicy, .refused, .ended:
            "the disk did not read or write its blocks"
        }
    }
}
