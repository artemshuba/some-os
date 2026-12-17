import Testing

@testable import StoreFormat

/// What is left when making a store, or opening one that has something to write again, does not come to its end:
/// the power goes, or the disk does not keep a write.
struct OpeningCutShortTests {
    /// How many times in a row the power goes.
    private static let lossCount = 2

    /// With two zones the top map leads to a separate map for each root copy. A transient failure
    /// reading both copies of a parent must never let a missing child copy pass unchecked.
    @Test func aFormatKeepsItsMarkUntilBothZoneMapsAreWhole() async throws {
        let count = 2 * StoreLayout.zoneBlockCount
        let layout = try #require(StoreLayout(blockCount: count))
        let whole = SimulatedDisk.marked(blockCount: count)
        let mark = whole.blocks[FreshMark.block]
        _ = try await whole.openEngine().publicationCount
        let zone = MapPlace(level: 0, index: 0)
        let copies = (0..<StoreLayout.slotCount).map { layout.mapBlocks(zone, slot: $0) }
        let mirror = try #require(copies.first { whole.blocks[$0.mirror] != SimulatedBlocks.blank }?.mirror)
        var unfinished = whole.blocks
        unfinished[FreshMark.block] = mark
        unfinished[mirror] = SimulatedBlocks.blank
        let repaired = SimulatedDisk(unfinished)
        _ = try await repaired.openEngine().publicationCount
        #expect(repaired.blocks.difference(from: whole.blocks) == nil)

        for start in 0..<repaired.requestCount {
            let disk = SimulatedDisk(unfinished, manner: .refusesDuring(start..<start + 2))
            let opened = try? await disk.openEngine().publicationCount

            if opened != nil || disk.blocks[FreshMark.block] != mark {
                #expect(disk.blocks[mirror] == whole.blocks[mirror], "requests from \(start)")
            }

            disk.setManner(.faithful)
            _ = try await disk.openEngine().publicationCount
            #expect(disk.blocks.difference(from: whole.blocks) == nil, "retry after requests from \(start)")
        }
    }

    /// Every disk that opening writes to: a new extent, a store whose mark is still there, and all stores without
    /// any copies of their publications that leave one of each.
    private static func disksToFinish() async throws -> [SimulatedBlocks] {
        var disks = [SimulatedDisk.marked(blockCount: StoreBeforeOpening.blockCount).blocks]

        for store in try await StoreBeforeOpening.all() {
            let choices = [nil, 0, 1]

            for first in choices {
                for second in store.publications.count > 1 ? choices : [nil] {
                    // The mark lies where a copy of a later publication does, not of the first.
                    let left = store.losing { publication, copy in copy == (publication == 0 ? first : second) }

                    if store.hasMark || first != nil || second != nil {
                        disks.append(left.blocks)
                    }
                }
            }
        }

        // The power went before the format was checked, and a copy of its root or of a map is not there.
        for store in try await StoreBeforeOpening.all() where store.hasMark {
            for block in store.copies.flatMap({ [$0.primary, $0.mirror] }) {
                var blocks = store.blocks
                blocks[block] = SimulatedBlocks.blank
                disks.append(blocks)
            }
        }

        return disks
    }

    /// Requires that a store opens on `blocks` and leaves `finished`, also when the power goes at any moment while
    /// it does, `lossCount` times one after another. Returns how many times it went.
    private static func requireFinish(
        of blocks: SimulatedBlocks, as finished: SimulatedBlocks, lossCount: Int,
        using random: inout SeededGenerator, _ what: Comment
    ) async throws -> Int {
        let disk = SimulatedDisk(blocks)
        _ = try await disk.openEngine().publicationCount
        #expect(disk.blocks.difference(from: finished) == nil, what)

        guard lossCount > 0 else {
            return 0
        }

        var count = 0
        let events = disk.events

        for moment in 0...events.count {
            let loss = PowerLoss(after: events.prefix(moment), on: blocks)

            // After the first loss a few choices do, each of which is tried at every moment again.
            let all = loss.fates(count: 4, using: &random)
            let choices = lossCount == Self.lossCount ? all : Array(all.shuffled(using: &random).prefix(3))

            for fates in choices {
                count += 1
                count += try await requireFinish(
                    of: loss.disk(after: fates), as: finished, lossCount: lossCount - 1, using: &random, what)
            }
        }

        return count
    }

    /// Opening writes nothing that the next opening cannot do without: it finishes what was begun, to the same
    /// bytes, and makes no store where one was.
    @Test func aLossOfPowerWhileAStoreIsMadeOrMendedIsMadeGoodByTheNextOpening() async throws {
        let disks = try await Self.disksToFinish()

        let count = try await withThrowingTaskGroup(of: Int.self) { group in
            for (index, blocks) in disks.enumerated() {
                group.addTask {
                    let disk = SimulatedDisk(blocks)
                    _ = try await disk.openEngine().publicationCount
                    var random = SeededGenerator(seed: UInt64(index))
                    return try await Self.requireFinish(
                        of: blocks, as: disk.blocks, lossCount: Self.lossCount, using: &random, "disk \(index)")
                }
            }

            return try await group.reduce(0, +)
        }

        #expect(count > 10_000)
    }

    /// The disk answers one write and does not keep it, whichever it is. Opening reads back what it wrote, so it
    /// writes that again or refuses, and done again on a disk that keeps everything it finishes.
    @Test func aWriteThatIsNotKeptIsNoticed() async throws {
        var refusedCount = 0

        for (index, blocks) in try await Self.disksToFinish().enumerated() {
            let finished = SimulatedDisk(blocks)
            _ = try await finished.openEngine().publicationCount
            #expect(finished.writeCount > 0)

            for write in 0..<finished.writeCount {
                let disk = SimulatedDisk(blocks, manner: .forgets(write: write))

                do throws(StoreFailure) {
                    _ = try await disk.openEngine().publicationCount
                    let difference = disk.blocks.difference(from: finished.blocks)
                    #expect(difference == nil, "write \(write) to disk \(index) was missed")
                } catch {
                    #expect(error == .notKept, "write \(write) to disk \(index)")
                    refusedCount += 1
                }

                _ = try await disk.openEngine().publicationCount
                #expect(disk.blocks.difference(from: finished.blocks) == nil, "write \(write) to disk \(index)")
            }
        }

        #expect(refusedCount > 0)
    }
}
