import SiteFormat
import Store
import StoreFormat
import someOS

/// The next revision of the site while its files come: a transaction, which nobody sees until ``commit()``.
///
/// Files are written in the runs that cost the store least. Letting it go drops all of it.
struct SiteUpdate: ~Copyable {
    /// The pages of the longest run.
    static var runPages: Int { (LargeKey.maximumTransferByteCount - 1) / PageBuffer.pageByteCount + 1 }

    /// What is published.
    private let list: PublishedList

    /// The manifest of the revision before; nil when there is none that can be read.
    private let base: SiteManifest?

    private let tools: PublisherTools
    private var transaction: Transaction

    /// The bytes of the file under way that were not written yet; nil while there are none, and once their pages
    /// went with a write that failed.
    private var run: PageBuffer?
    private var runByteCount = 0

    /// How many bytes of that file were written.
    private var writtenByteCount: UInt64 = 0

    /// Whether the store has the file under way already.
    private var isStored = false

    /// The update that makes `list` the site on top of `transaction`.
    init(
        to list: PublishedList, on transaction: consuming Transaction, using tools: PublisherTools
    ) async throws(StoreError) {
        base = try await Self.openBase(of: &transaction, using: tools)
        self.list = list
        self.tools = tools
        self.transaction = transaction
        run = nil
    }

    /// The manifest that `transaction` starts from. What it cannot read is no site, and nobody knows which files
    /// belong to it: the transaction then starts from an empty collection.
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
            var pages = try takeRun()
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

    /// Writes the bytes that wait to the file `index`.
    private mutating func writeRun(of index: Int) async throws(StoreError) {
        let pages = try takeRun()
        let key = LargeKey(list.files[index].contentName)
        let written = try await transaction.write(key, at: writtenByteCount, count: runByteCount, from: pages)
        run = .some(written)
        writtenByteCount += UInt64(runByteCount)
        runByteCount = 0
    }

    /// The pages of the run under way, or new ones.
    private mutating func takeRun() throws(StoreError) -> PageBuffer {
        if let pages = run.take() {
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

        for name in namesToRemove(under: manifest) {
            try await transaction.remove(LargeKey(name))
        }

        try await transaction.set(SiteManifest.key, to: manifest, using: tools.allowance)
        return try await transaction.commit().revision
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
