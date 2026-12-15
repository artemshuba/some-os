import _Concurrency

/// What one walk knows of every block of a store: a page of marks for each zone, the ones last used in
/// memory.
///
/// When there is room in memory for all pages, nothing goes to the disk. Otherwise the ones not used go
/// to the store's two bitmaps and come back. What another walk left there is never read: a zone's page
/// is blank until this one wrote it.
struct BlockMarks: Sendable {
    /// One page in memory.
    private struct Kept {
        /// The page.
        var page: MarkPage

        /// Whether the disk does not have it like this.
        var isChanged = false

        /// When it was last used, as ``useCount`` counts.
        var lastUse: UInt64
    }

    /// Where everything lies.
    private let layout: StoreLayout

    /// The number the pages on the disk bear.
    private let pass: UInt64

    /// How many pages may be in memory.
    private let pageLimit: Int

    /// The pages in memory.
    private var pages: [Kept] = []

    /// How many times a page was used.
    private var useCount: UInt64 = 0

    /// The zones whose pages on the disk are this walk's.
    private var written: ZoneSummary

    /// The zones a mark was set in since ``forgetTouched()``.
    private(set) var touched: ZoneSummary

    /// The marks of the store of `layout`, no block marked, with at most `pageLimit` pages in memory. The
    /// pages on the disk bear the number `pass`.
    init(layout: StoreLayout, pass: UInt64, pageLimit: Int) {
        precondition(pageLimit > 0, "marks have no page to be made in")
        self.layout = layout
        self.pass = pass
        self.pageLimit = pageLimit
        written = ZoneSummary(zoneCount: layout.zoneCount)
        touched = ZoneSummary(zoneCount: layout.zoneCount)
    }

    // MARK: - One block's mark

    /// The mark of the block `block`.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``, as all here do when a page
    ///   did not go to the disk or come back as it was. The marks are of no use then.
    mutating func mark<Medium: StoreMedium & ~Copyable>(
        of block: Int,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> BlockMark {
        let index = try await index(ofZone: block / StoreLayout.zoneBlockCount, on: medium)
        return pages[index].page[block % StoreLayout.zoneBlockCount]
    }

    /// Gives each of `blocks` the mark `mark`.
    mutating func set<Medium: StoreMedium & ~Copyable>(
        _ mark: BlockMark,
        for blocks: Range<Int>,
        on medium: borrowing Medium
    ) async throws(StoreFailure) {
        for block in blocks {
            let zone = block / StoreLayout.zoneBlockCount
            let index = try await index(ofZone: zone, on: medium)
            pages[index].page[block % StoreLayout.zoneBlockCount] = mark
            pages[index].isChanged = true
            touched.insert(zone)
        }
    }

    // MARK: - A zone's marks

    /// The marks of the zone `zone`.
    mutating func page<Medium: StoreMedium & ~Copyable>(
        ofZone zone: Int,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> MarkPage {
        pages[try await index(ofZone: zone, on: medium)].page
    }

    /// The first pending block from `block` on in its zone; nil when the zone has none.
    mutating func firstPending<Medium: StoreMedium & ~Copyable>(
        from block: Int,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> Int? {
        let zone = block / StoreLayout.zoneBlockCount
        let index = try await index(ofZone: zone, on: medium)
        let bit = pages[index].page.firstPending(from: block % StoreLayout.zoneBlockCount)
        return bit.map { zone * StoreLayout.zoneBlockCount + $0 }
    }

    /// Makes the tentative blocks of the zone `zone` protected, when `isAccepted`, or else them and the
    /// pending ones unseen.
    mutating func settleTentative<Medium: StoreMedium & ~Copyable>(
        inZone zone: Int,
        isAccepted: Bool,
        on medium: borrowing Medium
    ) async throws(StoreFailure) {
        let index = try await index(ofZone: zone, on: medium)

        guard !pages[index].page.isSettled else {
            return
        }

        if isAccepted {
            pages[index].page.acceptTentative()
        } else {
            pages[index].page.rejectTentative()
        }

        pages[index].isChanged = true
    }

    /// Starts ``touched`` anew.
    mutating func forgetTouched() {
        touched.removeAll()
    }

    // MARK: - Pages

    /// Which of ``pages`` is the zone `zone`'s, once it is in memory.
    private mutating func index<Medium: StoreMedium & ~Copyable>(
        ofZone zone: Int,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> Int {
        useCount += 1

        if let index = pages.firstIndex(where: { $0.page.zone == zone }) {
            pages[index].lastUse = useCount
            return index
        }

        if pages.count >= pageLimit {
            try await removeOldestPage(on: medium)
        }

        let page =
            written.contains(zone)
            ? try await MarkPage(zone: zone, pass: pass, in: layout, on: medium)
            : MarkPage(zone: zone)
        pages.append(Kept(page: page, lastUse: useCount))
        return pages.count - 1
    }

    /// Takes the page out of memory that was not used for longest, to the disk if it has to go there.
    private mutating func removeOldestPage<Medium: StoreMedium & ~Copyable>(
        on medium: borrowing Medium
    ) async throws(StoreFailure) {
        guard let index = pages.indices.min(by: { pages[$0].lastUse < pages[$1].lastUse }) else {
            return
        }

        let oldest = pages.remove(at: index)

        guard oldest.isChanged else {
            return
        }

        let zone = oldest.page.zone
        try await oldest.page.write(pass: pass, in: layout, on: medium)

        guard !written.contains(zone) else {
            return
        }

        // The zones that share its bit are taken for written from now on, so they have to be. None of them
        // was taken from the disk before, so whatever is in memory of them goes there later.
        for other in written.group(of: zone) where other != zone {
            try await MarkPage(zone: other).write(pass: pass, in: layout, on: medium)
        }

        written.insert(zone)
    }
}
