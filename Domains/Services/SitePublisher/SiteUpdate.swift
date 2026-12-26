import SiteFormat
import Store
import StoreFormat
import someOS

/// The next revision of the site while its files come: a transaction, which nobody sees until ``commit()``.
///
/// Files are written in the runs that cost the store least. When it has to make room first, the update waits with
/// all that it wrote: its client need not send anything again. Letting it go drops all of it.
struct SiteUpdate: ~Copyable {
    /// The pages of the longest run.
    static var runPages: Int { (LargeKey.maximumTransferByteCount - 1) / PageBuffer.pageByteCount + 1 }

    /// What is published.
    private let list: PublishedList

    /// The manifest of the revision before; nil when there is none that describes a site.
    private let base: SiteManifest?

    /// The site that the transaction changes.
    private let collection: SiteCollection

    private let tools: PublisherTools
    private var transaction: Transaction

    /// The bytes of the file under way that were not written yet; nil before the first.
    private var run: PageBuffer?
    private var runByteCount = 0

    /// Pages to send the store a copy of ``run`` in, which a refusal takes; nil while there are none.
    private var copy: PageBuffer?

    /// How many bytes of that file were written.
    private var writtenByteCount: UInt64 = 0

    /// Whether the store has the file under way already.
    private var isStored = false

    /// The update that makes `list` the site in `collection`, on top of `transaction`.
    init(
        to list: PublishedList, on transaction: consuming Transaction, of collection: SiteCollection,
        using tools: PublisherTools
    ) async throws(StoreError) {
        base = try await Self.openBase(of: &transaction, using: tools)
        self.list = list
        self.collection = collection
        self.tools = tools
        self.transaction = transaction
        run = nil
        copy = nil
    }

    /// The manifest that `transaction` starts from. Without one that describes a site nobody knows which files are
    /// good: the transaction then starts from an empty collection.
    private static func openBase(
        of transaction: inout Transaction, using tools: PublisherTools
    ) async throws(StoreError) -> SiteManifest? {
        guard transaction.base > 0 else {
            return nil
        }

        if let manifest = try await SiteManifest.read(in: transaction, using: tools.allowance) {
            return manifest
        }

        try await transaction.restore(revision: 0)
        return nil
    }

    // MARK: - Files

    /// Does what `event`, the last that `input` gave, says of the files.
    mutating func take(_ event: PublicationEvent, from input: borrowing PublicationInput) async throws(StoreError) {
        switch event {
        case .content(let range, let index, let offset):
            if offset == 0 { try await start(index) }
            if !isStored { try await add(range, of: input, to: index) }

        case .fileEnded(let index):
            if list.files[index].byteCount == 0 { try await start(index) }
            if !isStored { try await writeRest(of: index) }

        case .needsMore, .request, .refused:
            break
        }
    }

    /// Finds out whether the file `index` has to be written, and makes way for it if so.
    private mutating func start(_ index: Int) async throws(StoreError) {
        let file = list.files[index]
        let key = LargeKey(file.contentName)
        let length = try await transaction.length(of: key)

        isStored = length == file.byteCount && isKnown(index)
        runByteCount = 0
        writtenByteCount = 0

        if !isStored, length != nil {
            try await transaction.remove(key)
        }
    }

    /// Whether the revision before or an earlier file of this one has the bytes of the file `index`. The entry's
    /// name alone does not say so: it holds a part of the digest.
    private func isKnown(_ index: Int) -> Bool {
        let digest = list.files[index].digest
        return list.files[..<index].contains { $0.digest == digest }
            || base?.files.contains { $0.digest == digest } == true
    }

    /// Adds the bytes `range` of what `input` gave to the file `index`, and writes each run that is full.
    private mutating func add(
        _ range: Range<Int>, of input: borrowing PublicationInput, to index: Int
    ) async throws(StoreError) {
        var start = range.lowerBound

        while start < range.upperBound {
            var pages = try pages(orNewFor: run.take())
            let count = min(LargeKey.maximumTransferByteCount - runByteCount, range.upperBound - start)
            input.copyBytes(start..<start + count, into: &pages, at: runByteCount)
            run = .some(pages)
            runByteCount += count
            start += count

            if runByteCount == LargeKey.maximumTransferByteCount {
                try await writeRun(of: index)
            }
        }
    }

    /// Writes the last run of the file `index`. An empty file has one of no bytes, which makes its entry.
    private mutating func writeRest(of index: Int) async throws(StoreError) {
        if runByteCount > 0 || writtenByteCount == 0 {
            try await writeRun(of: index)
        }
    }

    /// Writes the bytes that wait to the file `index`, once there is room.
    private mutating func writeRun(of index: Int) async throws(StoreError) {
        let key = LargeKey(list.files[index].contentName)
        var isWritten = false
        #if SITE_TEST
            // Refuse the second run once, even when background reclamation finishes before the write.
            var refuseOnce =
                writtenByteCount == UInt64(LargeKey.maximumTransferByteCount)
                && list.files[index].path.elementsEqual("/test/wait-for-room".utf8)
        #endif

        while !isWritten {
            let pages = try copyRun()

            do throws(StoreError) {
                #if SITE_TEST
                    if refuseOnce {
                        refuseOnce = false
                        throw StoreError.reclaiming(SpaceTicket(neededBlockCount: 1, storedBlockCount: 0))
                    }
                #endif
                copy = .some(try await transaction.write(key, at: writtenByteCount, count: runByteCount, from: pages))
                isWritten = true
            } catch {
                try await collection.waitForRoom(after: error)
            }
        }

        writtenByteCount += UInt64(runByteCount)
        runByteCount = 0
    }

    /// Pages with the bytes that wait.
    private mutating func copyRun() throws(StoreError) -> PageBuffer {
        let source = try pages(orNewFor: run.take())
        var target = try pages(orNewFor: copy.take())

        source.withBytes { source in
            target.withMutableBytes { target in
                for index in 0..<runByteCount {
                    target[index] = source[index]
                }
            }
        }

        run = .some(source)
        return target
    }

    /// `pages`, or new ones for a run when that is nil.
    private func pages(orNewFor pages: consuming PageBuffer?) throws(StoreError) -> PageBuffer {
        if let pages {
            return pages
        }

        do throws(PageError) {
            return try tools.allowance.take(pages: Self.runPages)
        } catch {
            throw .outOfResources
        }
    }

    // MARK: - The end

    /// Makes the files the site's next revision, all at once, and returns its number. Only for files that came
    /// whole.
    consuming func commit() async throws(StoreError) -> UInt64 {
        let manifest = SiteManifest(publishing: list, after: base)

        // The manifest is written from pages of its own.
        run = nil
        copy = nil

        for name in namesToRemove(under: manifest) {
            try await transaction.remove(LargeKey(name))
        }

        let stored = try await store(manifest)
        try await transaction.set(SiteManifest.key, to: stored)
        return try await transaction.commit(waitingForRoomIn: collection.store).revision
    }

    /// Stores `manifest`, once there is room.
    private mutating func store(_ manifest: SiteManifest) async throws(StoreError) -> ObjectID<SiteManifest> {
        while true {
            do throws(StoreError) {
                return try await transaction.put(manifest, using: tools.allowance)
            } catch {
                try await collection.waitForRoom(after: error)
            }
        }
    }

    /// The entries of the revision before that `manifest` has no file for. Earlier revisions keep them.
    private func namesToRemove(under manifest: SiteManifest) -> [StoreName] {
        let kept = manifest.files.map { $0.contentName }
        var names: [StoreName] = []

        for file in base?.files ?? [] {
            let name = file.contentName

            if !kept.contains(name), !names.contains(name) {
                names.append(name)
            }
        }

        return names
    }
}
