import Block
import Store
import StoreFormat
import someOS

/// The storage domain: it keeps a store on a run of the disk's blocks, and serves each client the one
/// collection the kernel gave it the right to.
///
/// It asks the disk how large it is and what it does with writes, opens the store it holds, or makes one
/// where the disk's maker marked a new one and the kernel lets it, and then serves every client until the
/// last lets go. The format and the order of writes that makes a commit durable are the `StoreFormat`
/// library's; who may see what is decided here (``StorageService``, ``SessionState``).
///
/// It keeps nothing a next life needs: whatever ends it, the next opens the store as the disk holds it.
/// Beside its clients it makes room in the store (``SharedStore/makeRoom()``), and reads all of it when an
/// inspector asks (``SharedStore/scrub(while:)``). A life the kernel asks to fault does so in its first commit
/// or while it makes room (``StorageFault``).
public enum Storage: DomainProgram {
    public static let name: StaticString = "storage"

    /// The pages of its allowance: the most are an object of 16 blocks that it walks over, a piece of it on the
    /// way there, of 15 at most, and the block it was found by. Its clients' buffers are theirs.
    public static let allowancePages = 32

    /// 2 MiB: at every limit of its sessions at once, with 2,048 large values that they change, a commit and
    /// while it makes room, it takes about 1 MiB on a small disk, and on a large one it holds some 30 more maps
    /// of 4 KiB. Memory is taken as it is needed, not at the start.
    public static let heapPageCount = 512

    /// How many endings wait for the main task: the service sends one for each client, and one more.
    private static let endingCapacity = 8

    /// The blocks of a mebibyte, in which its line counts the store.
    private static let blocksPerMebibyte = 256

    /// The kibibytes of a block, in which its line counts the room left.
    private static let kibibytesPerBlock = 4

    public static func run(_ grant: borrowing StorageGrant) async {
        let watch = CommitWatch(for: grant.fault)
        let engine: StoreEngine<DiskMedium>

        do throws(StorageRefusal) {
            engine = try await open(grant, watchedBy: watch)
        } catch {
            try? await grant.findings.send(error.finding)
            await grant.console.write("opened no store: \(error.reason)")
            return
        }

        let mebibytes = engine.blockCount / blocksPerMebibyte
        try? await grant.findings.send(.store(mebibytes: mebibytes))
        await grant.console.write(
            engine.publicationCount == 1
                ? "opened an empty store of \(mebibytes) MiB"
                : "opened a store of \(mebibytes) MiB, published \(engine.publicationCount) times, with room for "
                    + "\(engine.ordinaryFreeBlockCount * kibibytesPerBlock) KiB")

        do throws(ChannelError) {
            let endings = try makeChannel(of: StorageEnding.self, capacity: endingCapacity)
            let store = SharedStore(engine, watchedBy: watch)
            let service = StorageService(of: store, endings: endings.first)
            let finished = await serve(grant, with: service, endings: endings.second)

            if let line = await store.report.line {
                await grant.console.write(line)
            }

            await grant.console.write(
                finished
                    ? "served its clients until they let go"
                    : "what it published failed on its way to the disk, so it ends: the next to open the store finds out"
            )
        } catch {
            await grant.console.write("could not make its channels")
        }
    }

    /// Opens the store on the blocks `grant` gives it, or makes it there, with commits that `watch` follows.
    private static func open(
        _ grant: borrowing StorageGrant, watchedBy watch: CommitWatch
    ) async throws(StorageRefusal) -> StoreEngine<DiskMedium> {
        let extent = try DiskExtent(from: grant.firstBlock, of: try await geometry(of: grant.disk))

        guard let disk = try? grant.disk.duplicate(), let allowance = try? grant.allowance.duplicate() else {
            throw .noDisk
        }

        do throws(StoreFailure) {
            return try await StoreEngine.open(
                DiskMedium(extent, of: disk, allowance: allowance, watchedBy: watch),
                provision: grant.mayMakeStore ? .fresh(firstBlock: grant.firstBlock) : .existing)
        } catch {
            throw .store(error)
        }
    }

    /// What `disk` is, as its domain says. What an earlier life asked of it is done by then.
    private static func geometry(of disk: borrowing Sender<BlockRequest>) async throws(StorageRefusal) -> BlockGeometry
    {
        do throws(ChannelError) {
            let answers = try makeChannel(of: BlockReply.self, capacity: 1)
            try await disk.send(.measure(replyingOn: answers.first))

            if let geometry = try await answers.second.receive().geometry {
                return geometry
            }
        } catch {
            throw .noDisk
        }

        throw .noDisk
    }

    /// Serves every client and inspector of `grant` with `service` until the last has left; returns false when
    /// the store ended before, which ends every client's service with it.
    private static func serve(
        _ grant: borrowing StorageGrant,
        with service: StorageService,
        endings: borrowing Receiver<StorageEnding>
    ) async -> Bool {
        await withDiscardingTaskGroup { group in
            var clientCount = 0
            group.addTask { await service.makeRoom() }

            while let requests = try? await grant.inspectors.receive() {
                let served = ServedInspector(requests)
                clientCount += 1
                group.addTask { await service.serve(served) }
            }

            while let client = try? await grant.clients.receive() {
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

            await service.finish()
            return true
        }
    }
}
