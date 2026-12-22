import Darwin
import ProgramLibrary
import StoreFormat

/// A data disk's image with the programs in its store: what the tool makes, fills and lists.
///
/// The store is the kernel's own engine over a file, so the image is one a machine wrote.
struct ProgramDisk: ~Copyable {
    /// The most entries one installation changes: the image's and the manifest's.
    private static let editLimit = 2

    /// The store in the image.
    private var engine: StoreEngine<FileMedium>

    /// The disk in the image at `path`.
    init(openingImageAt path: String) async throws(ProgramDiskError) {
        let medium = try FileMedium(openingImageAt: path)

        do {
            engine = try await StoreEngine.open(medium)
        } catch {
            throw .store(error)
        }
    }

    /// A new disk without programs, in an image of `byteCount` bytes at `path`, where nothing may be.
    init(makingImageAt path: String, byteCount: Int) async throws(ProgramDiskError) {
        let medium = try FileMedium(makingImageAt: path, byteCount: byteCount)

        do {
            engine = try await Self.format(medium)
        } catch {
            unsafe unlink(path)
            throw .store(error)
        }
    }

    /// Makes a store of all of `medium`, a new file.
    private static func format(
        _ medium: consuming FileMedium
    ) async throws(StoreFailure) -> StoreEngine<FileMedium> {
        guard medium.blockCount > FreshMark.block else {
            throw .tooSmall
        }

        let mark = FreshMark(firstBlock: 0, blockCount: medium.blockCount)
        var buffer = FileBuffer(blockCount: 1)
        buffer.withMutableBytes { mark.store(into: &$0) }
        _ = try await medium.write(buffer, at: FreshMark.block)

        return try await StoreEngine.open(medium, provision: .fresh(firstBlock: 0))
    }

    /// The programs on the disk.
    func manifest() async throws(ProgramDiskError) -> ProgramManifest {
        try await manifest(in: try await entries())
    }

    /// Puts the program of `installation` on the disk, in place of the one of its name when there is one.
    ///
    /// The image and the manifest that names it become the newest in one commit: a loss of power leaves the
    /// programs as they were or as they are to be. Images that were replaced take room until it is needed.
    mutating func install(_ installation: Installation) async throws(ProgramDiskError) {
        do {
            try await commit(installation)
        } catch .store(.full) {
            try await makeRoom()
            try await commit(installation)
        }
    }

    // MARK: - Reading

    /// The entries of the programs' newest revision; nil when nothing was installed.
    private func entries() async throws(ProgramDiskError) -> StoredLink? {
        do {
            return try await engine.head(of: ProgramManifest.collection)?.entries
        } catch {
            throw .store(error)
        }
    }

    /// The manifest among `entries`, the empty one when they have none.
    private func manifest(in entries: StoredLink?) async throws(ProgramDiskError) -> ProgramManifest {
        guard let object = try await value(of: ProgramManifest.entry, in: entries) else {
            return ProgramManifest()
        }

        do {
            return try object.decoded()
        } catch {
            throw .badManifest(error)
        }
    }

    /// The object that the entry `name` stands for in `entries`; nil when there is no such entry.
    private func value(
        of name: StoreName,
        in entries: StoredLink?
    ) async throws(ProgramDiskError) -> ObjectContents? {
        let buffer: FileBuffer

        do throws(StoreFailure) {
            guard let link = try await engine.value(of: name, in: entries) else {
                return nil
            }

            guard !link.isLargeValue else {
                throw StoreFailure.refused(.wrongSchema)
            }

            buffer = try await engine.read(link, into: FileBuffer(blockCount: link.blockCount)).takeBuffer()
        } catch {
            throw .store(error)
        }

        do {
            return try ObjectContents(in: buffer.bytes.span)
        } catch {
            throw .badManifest(error)
        }
    }

    // MARK: - Writing

    /// Writes the image and commits it with the manifest that names it.
    private mutating func commit(_ installation: Installation) async throws(ProgramDiskError) {
        let program = installation.program
        let entries = try await entries()
        var manifest = try await manifest(in: entries)
        manifest.install(program)

        // The manifest is encoded first: one that is full costs no writing.
        let object = try Self.object(of: manifest)

        do throws(StoreFailure) {
            var edits = EntryEdits(limit: Self.editLimit)

            if let image = installation.image {
                _ = edits.set(program.imageName, to: .draft(try await write(image)))
            } else {
                _ = edits.remove(program.imageName)
            }

            let stored = try await engine.put(object, knowing: KnownObjects(limit: 0))
            _ = edits.set(ProgramManifest.entry, to: stored.link)
            _ = try await engine.commit(edits, onto: entries, of: ProgramManifest.collection, keepsHistory: false)
        } catch {
            throw .store(error)
        }
    }

    /// The object that holds `manifest`.
    ///
    /// - Throws: ``ProgramDiskError/tooManyPrograms`` when it does not fit one. It has no links, so that is all
    ///   that can be wrong.
    private static func object(of manifest: ProgramManifest) throws(ProgramDiskError) -> ClientObject<FileBuffer> {
        let contents: ObjectContents

        do {
            contents = try ObjectContents(encoding: manifest)
        } catch {
            throw .tooManyPrograms
        }

        var buffer = FileBuffer(blockCount: contents.header.blockCount)
        buffer.withMutableBytes { contents.store(into: &$0) }

        do {
            return try ClientObject(buffer)
        } catch {
            throw .store(error)
        }
    }

    /// Writes `image` as a large value that nothing stands for yet.
    private mutating func write(_ image: [UInt8]) async throws(StoreFailure) -> LargeDraft {
        var draft = LargeDraft(of: .empty)
        var offset = 0

        while offset < image.count {
            let part = image[offset..<min(offset + LargeValue.maximumTransferByteCount, image.count)]
            draft = try await engine.write(FileBuffer(holding: part), count: part.count, at: UInt64(offset), to: draft)
            offset = part.endIndex
        }

        return draft
    }

    /// Frees what no revision leads to any more: a whole cycle, however many steps it takes.
    private mutating func makeRoom() async throws(ProgramDiskError) {
        engine.startReclaiming()

        do {
            while try await engine.reclaim() == nil {}
        } catch {
            throw .store(error)
        }
    }
}
