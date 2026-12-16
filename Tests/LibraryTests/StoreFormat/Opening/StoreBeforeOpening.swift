import Testing

@testable import StoreFormat

/// A disk as it may be found when a store is to be opened on it, and what is known of the store: where a test
/// of opening starts.
struct StoreBeforeOpening: Sendable {
    /// The blocks of the stores: those of the demonstration's.
    static let blockCount = 768

    /// The commits of each store that is whole: the current publication comes to lie in each of the three
    /// slots, and once in the one where the first lay.
    private static let commitCounts = [0, 1, 2, 3, 5]

    /// What the disk holds.
    var blocks: SimulatedBlocks

    /// The store's publications, the current one first.
    let publications: [Publication]

    /// The store's first publication, which making it left.
    let first: Publication

    /// Where everything lies that the current publication and the one before it lead to and that has two copies.
    let copies: [BlockPair]

    /// Whether the first block still bears the mark of a new extent, as the power went before it was cleared.
    let hasMark: Bool

    /// Where the two copies of each publication lie, the current one's first.
    var publicationCopies: [BlockPair] {
        publications.map { layout.publicationBlocks(slot: $0.slot) }
    }

    /// The publication that opens when all copies of ``publications`` are gone; nil when none does.
    ///
    /// An extent that still bears its mark has no data yet, and the same store is made again. Beside the third
    /// publication and the second, the first is still there, and nothing on the disk tells it from a new store's.
    var firstWithoutPublications: Publication? {
        let isFirstLeft = publications.map { $0.generation } == [3, 2]
        return hasMark || isFirstLeft ? first : nil
    }

    /// Where everything lies in the store.
    private let layout: StoreLayout

    /// Every store to start from: one that was just made, with its mark and without it, and ones of some commits.
    static func all() async throws -> [StoreBeforeOpening] {
        var stores: [StoreBeforeOpening] = []

        for commitCount in commitCounts {
            stores.append(try await StoreBeforeOpening(commitCount: commitCount, hasMark: false))
        }

        return stores + [try await StoreBeforeOpening(commitCount: 0, hasMark: true)]
    }

    /// A store of `commitCount` commits, some history let go between them.
    private init(commitCount: Int, hasMark: Bool) async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        let mark = disk.blocks[FreshMark.block]
        var engine = try await disk.openEngine()
        first = engine.current

        for commit in 0..<commitCount {
            _ = try await engine.commit(SampleDocument(title: "\(commit)"), as: "x", of: "notes")

            if commit == 3 {
                try await engine.removeRevisions([1], of: "notes")
            }
        }

        publications = try await StoreAudit.pair(on: disk)
        layout = try #require(StoreLayout(blockCount: Self.blockCount))
        var copies: [BlockPair] = []

        for publication in publications {
            for pair in try await StoreAudit(of: publication, on: disk).copies where !copies.contains(pair) {
                copies.append(pair)
            }
        }

        self.copies = copies
        self.hasMark = hasMark
        blocks = disk.blocks

        if hasMark {
            blocks[FreshMark.block] = mark
        }
    }

    /// The same store without the copies of its publications that `isLost` names by the publication, the current
    /// one 0, and the copy, the first one 0.
    func losing(_ isLost: (_ publication: Int, _ copy: Int) -> Bool) -> StoreBeforeOpening {
        var store = self

        for (publication, pair) in publicationCopies.enumerated() {
            for (copy, block) in [pair.primary, pair.mirror].enumerated() where isLost(publication, copy) {
                store.blocks[block] = SimulatedBlocks.blank
            }
        }

        return store
    }
}
