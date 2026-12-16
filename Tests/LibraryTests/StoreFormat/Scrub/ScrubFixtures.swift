import Testing

@testable import StoreFormat

extension StoreEngine where Medium == SimulatedMedium {
    /// Scrubs the store to the end, with nobody else there, and returns what came of it.
    mutating func scrubAll(_ limits: ReclaimLimits = ReclaimLimits()) async throws(StoreFailure) -> ScrubReport {
        #expect(startScrubbing(limits) == true)

        while try await goOnScrubbing() {}

        #expect(isScrubbing == false && space.marks == nil)
        return scrubReport
    }
}

/// A store with everything a store may have, and what a scrub of it has to read.
struct ScrubbedStore {
    /// The collection of notes, with an older revision.
    static var notes: StoreName { "notes" }

    /// The store's disk, on which nothing happened yet.
    let disk: SimulatedDisk

    /// Where everything lies that is stored twice, for either publication.
    let copies: [BlockPair]

    /// The blocks of values, which are stored once.
    let singleBlocks: [Int]

    /// Makes a store with holes alone, so that its larger values lie in pieces: one of them links to another, and a
    /// value is larger than an object.
    init(blockCount: Int = 1024) async throws {
        let holed = try await HoledStore.disk(blockCount: blockCount)
        var engine = try await holed.openEngine()
        let large = SampleDocument(title: "large", body: [UInt8](repeating: 7, count: 20_000))
        var follower = SampleDocument(title: "follower", body: [UInt8](repeating: 8, count: 6_000))
        follower.origin = try ObjectID(of: large)
        let largeLink = try await engine.put(large)
        let followerLink = try await engine.put(follower, knowing: [largeLink])
        #expect(largeLink.places.primary.isFragmented && followerLink.places.primary.isFragmented)

        let film = try await engine.write(sampleBytes(100_000, seed: 1), at: 0, to: LargeDraft(of: .empty))
        _ = try await engine.commit(film, as: "film", of: Self.notes)
        _ = try await engine.commit(
            [.put(EntryRow(name: "follower", value: followerLink)), .put(EntryRow(name: "large", value: largeLink))],
            onto: try await engine.head(of: Self.notes)?.entries, of: Self.notes)
        try await self.init(of: holed)
    }

    /// The store on `disk`.
    init(of disk: SimulatedDisk) async throws {
        try await self.init(of: try await StoreAudit.pair(on: disk), on: disk)
    }

    /// What `publications` lead to on `disk`.
    init(of publications: [Publication], on disk: SimulatedDisk) async throws {
        var copies: [Int: BlockPair] = [:]
        var blocks: Set<Int> = []

        for publication in publications {
            let audit = try await StoreAudit(of: publication, on: disk)
            blocks.formUnion(audit.blocks)

            for pair in audit.copies {
                copies[pair.primary] = pair
            }
        }

        self.disk = SimulatedDisk(disk.blocks)
        self.copies = copies.values.sorted { $0.primary < $1.primary }
        singleBlocks = blocks.subtracting(self.copies.flatMap { [$0.primary, $0.mirror] }).sorted()
    }

    /// Another disk with the same store.
    func copy() -> SimulatedDisk {
        SimulatedDisk(disk.blocks)
    }
}
