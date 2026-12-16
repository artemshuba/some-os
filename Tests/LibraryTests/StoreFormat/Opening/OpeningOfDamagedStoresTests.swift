import Testing

@testable import StoreFormat

/// What opening does with stores of which any few blocks are bad: it shows the store there was, or refuses and
/// writes nothing.
struct OpeningOfDamagedStoresTests {
    /// What became of a block.
    private enum Damage: CaseIterable {
        /// It is all zero.
        case blank

        /// One of its first bytes changed, where everything stored says what it is.
        case flipped

        /// Its second half is gone.
        case halved

        /// It holds another block of the same store.
        case swapped
    }

    /// Ranges of seeds, each played by a task of its own.
    private static let seeds: [Range<UInt64>] = (0..<16).map { $0 * 250..<($0 + 1) * 250 }

    /// The most things that go bad in one store.
    private static let maximumDamageCount = 3

    /// How many bytes everything stored begins with that its checksum covers.
    private static let headByteCount = 64

    /// `block` of `blocks` after `damage`, which puts `other` there when it is a swap.
    private static func bytes(of block: Int, in blocks: SimulatedBlocks, after damage: Damage, _ other: Int) -> [UInt8]
    {
        switch damage {
        case .blank:
            return SimulatedBlocks.blank
        case .flipped:
            var bytes = blocks[block]
            bytes[block % headByteCount] ^= 1
            return bytes
        case .halved:
            let half = StoreGeometry.blockByteCount / 2
            return Array(blocks[block][..<half]) + [UInt8](repeating: 0, count: half)
        case .swapped:
            return blocks[other]
        }
    }

    /// Has up to ``maximumDamageCount`` things of `store` go bad, one copy of each or both, and returns which
    /// blocks did.
    private static func damage(_ store: inout StoreBeforeOpening, using random: inout SeededGenerator) -> Set<Int> {
        var touched: Set<Int> = []
        let whole = store.blocks

        for _ in 0..<Int.random(in: 1...maximumDamageCount, using: &random) {
            // Every other time one of the publications, of which there are few among all that has copies.
            let places = Bool.random(using: &random) ? store.publicationCopies : store.copies
            let pair = places[Int.random(in: 0..<places.count, using: &random)]
            let other = store.copies[Int.random(in: 0..<store.copies.count, using: &random)].primary
            let damage = Damage.allCases[Int.random(in: 0..<Damage.allCases.count, using: &random)]
            let choice = Int.random(in: 0..<4, using: &random)

            for block in choice == 0 ? [pair.primary] : choice == 1 ? [pair.mirror] : [pair.primary, pair.mirror] {
                store.blocks[block] = bytes(of: block, in: whole, after: damage, other)
                touched.insert(block)
            }
        }

        let blocks = store.blocks
        return touched.filter { blocks[$0] != whole[$0] }
    }

    /// Opens a copy of `store`, of which `damaged` are bad, as `provision` says; returns whether it opened.
    private static func open(
        _ store: StoreBeforeOpening, _ damaged: Set<Int>, _ provision: StoreProvision, _ what: Comment
    ) async throws -> Bool {
        let disk = SimulatedDisk(store.blocks)
        let opened: Publication

        do throws(StoreFailure) {
            opened = try await disk.openEngine(provision: provision).current
        } catch {
            #expect(disk.writeCount == 0, "a store was refused as \(error) and written to, \(what)")
            return false
        }

        // One that is gone in both copies looks as if it had never been written, which a loss of power leaves.
        let lostCount = store.publicationCopies.prefix { damaged.isSuperset(of: [$0.primary, $0.mirror]) }.count
        let expected = store.publications.dropFirst(lostCount).first ?? store.firstWithoutPublications
        #expect(opened == expected, "\(what)")

        // From here on nothing says that the store was never checked.
        if store.hasMark {
            #expect(disk.blocks[FreshMark.block] == SimulatedBlocks.blank, "\(what)")
            await #expect(throws: Never.self, "a store was finished that is not whole, \(what)") {
                _ = try await StoreAudit(of: opened, on: disk)
            }
        }

        let layout = try #require(StoreLayout(blockCount: StoreBeforeOpening.blockCount))

        for publication in try await StoreAudit.pair(on: disk) {
            let pair = layout.publicationBlocks(slot: publication.slot)
            #expect(disk.blocks[pair.primary] == disk.blocks[pair.mirror], "\(what)")
        }

        return true
    }

    @Test(arguments: seeds)
    func aStoreIsOpenedAsItWasOrRefusedAndLeftAlone(_ seeds: Range<UInt64>) async throws {
        let stores = try await StoreBeforeOpening.all()
        var openedCount = 0
        var refusedCount = 0

        for seed in seeds {
            var random = SeededGenerator(seed: seed)
            let index = Int.random(in: 0..<stores.count, using: &random)
            var store = stores[index]
            let damaged = Self.damage(&store, using: &random)

            for provision in [StoreProvision.existing, .fresh(firstBlock: SimulatedDisk.firstBlock)] {
                let isOpened = try await Self.open(
                    store, damaged, provision, "seed \(seed), store \(index) without blocks \(damaged.sorted())")
                openedCount += isOpened ? 1 : 0
                refusedCount += isOpened ? 0 : 1
            }
        }

        #expect(openedCount > seeds.count / 4 && refusedCount > seeds.count / 4, "\(openedCount), \(refusedCount)")
    }
}
