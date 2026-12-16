import Testing

@testable import StoreFormat

extension StoreEngine where Medium == SimulatedMedium {
    /// The two publications that nothing may be written over.
    var publications: [Publication] { [current] + (previous.map { [$0] } ?? []) }

    /// Everything the open sessions pinned.
    var pinnedLinks: [StoredLink] {
        var links: [StoredLink] = []
        var position = Pins.Position()

        while let link = pins.next(after: &position) {
            links.append(link)
        }

        return links
    }

    /// The limits of a cycle with as little memory as there can be.
    static var smallLimits: ReclaimLimits {
        var limits = ReclaimLimits()
        limits.markPageCount = 1
        limits.walk = StoreWalk.Limits(objectCount: 2, linkCount: 1)
        return limits
    }

    /// Makes room to the end, with nobody else there, and returns what came of it.
    @discardableResult
    mutating func reclaimAll(
        _ limits: ReclaimLimits = ReclaimLimits()
    ) async throws(StoreFailure) -> ReclaimOutcome {
        startReclaiming(limits)

        while true {
            if let outcome = try await reclaim() {
                return outcome
            }
        }
    }

    /// Every block that must be in use on `disk`: what the publications lead to, and what is pinned.
    func reachedBlocks(on disk: SimulatedDisk) -> Set<Int> {
        ReachedBlocks(of: publications, and: pinnedLinks, on: disk.blocks).blocks
    }

    /// Checks that no block is free on `disk` that anything leads to: neither for the engine, nor for
    /// whoever opens what is published.
    mutating func checkNothingReachedIsFree(on disk: SimulatedDisk, _ moment: String) async throws {
        for block in reachedBlocks(on: disk) {
            let isTaken = try await space.blocks.isTaken(block, on: space.medium)
            #expect(isTaken, "block \(block) is free and reached, \(moment)")
        }

        try await Self.checkNothingPublishedIsFree(on: disk, moment)
    }

    /// Checks that both publications on `disk` have every block in use that either leads to.
    static func checkNothingPublishedIsFree(on disk: SimulatedDisk, _ moment: String) async throws {
        let pair = try await StoreAudit.pair(on: disk)
        let medium = SimulatedMedium(disk: disk)
        let layout = try #require(StoreLayout(blockCount: disk.blockCount))
        var current = BlockMap(layout: layout, current: pair[0].map, previous: .initial)

        for block in ReachedBlocks(of: pair, on: disk.blocks).blocks {
            let isTaken = try await current.isTaken(block, on: medium)
            #expect(isTaken, "block \(block) is published as free and reached, \(moment)")
        }
    }

    /// Checks that exactly what is reached on `disk` is in use.
    mutating func checkNothingElseIsTaken(on disk: SimulatedDisk, _ moment: String) async throws {
        let reached = reachedBlocks(on: disk)
        #expect(space.blocks.freeBlockCount == space.layout.pool.count - reached.count, "\(moment)")
        #expect(current.sweptFreeBlockCount == space.blocks.freeBlockCount, "\(moment)")
        try await checkNothingReachedIsFree(on: disk, moment)
    }

    /// Reads every object that anything leads to, and checks each against its name and its seal.
    func checkEverythingReachedIsWhole() async throws {
        var left = publications.flatMap(RootWalk.roots(of:)).map { $0.link } + pinnedLinks
        var seen: Set<Int> = []

        while let link = left.popLast() {
            guard seen.insert(link.places.primary.block).inserted else {
                continue
            }

            // A walk reads nothing without links, and a piece of a large value is nothing to it.
            if link.places.primary.hasLinks {
                left += try await space.walkedObject(of: link).links
            } else if link.isLargeValue {
                _ = try await space.object(of: link)
            } else {
                _ = try await space.read(link, into: try space.medium.makeBuffer(blockCount: link.blockCount))
            }
        }
    }

    /// Every revision of `name` there is, the newest last, each with its documents.
    func allDocuments(of name: StoreName) async throws -> [UInt64: [StoreName: SampleDocument]] {
        var found: [UInt64: [StoreName: SampleDocument]] = [:]

        for row in try await history(of: name).allRows(in: space) {
            found[row.key] = try await documents(in: row.entries)
        }

        if let head = try await head(of: name) {
            found[head.revision] = try await documents(in: head.entries)
        }

        return found
    }
}
