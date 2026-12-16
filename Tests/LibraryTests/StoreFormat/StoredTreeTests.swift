import Testing

@testable import StoreFormat

struct StoredTreeTests {
    /// Blocks enough for every node the tests write.
    private static let blockCount = 1 << 17

    /// The row of `key` in the tests' trees; `version` tells it from another with the same key.
    private static func row(_ key: UInt64, version: UInt64 = 0) -> ChunkRow {
        ChunkRow(index: key, chunk: TreeSpace.link(key &* 31 &+ version))
    }

    /// Random edits with keys below `keyCount`, in their order: scattered, or of every key of one range.
    private static func edits(
        keyCount: UInt64,
        removalShare: Double,
        using random: inout SeededGenerator
    ) -> [TreeEdit<ChunkRow>] {
        var keys: Set<UInt64> = []

        if Bool.random(using: &random) {
            for _ in 0..<Int.random(in: 1...200, using: &random) {
                keys.insert(.random(in: 0..<keyCount, using: &random))
            }
        } else {
            let first = UInt64.random(in: 0..<keyCount, using: &random)
            keys.formUnion(first..<min(keyCount, first + .random(in: 1...700, using: &random)))
        }

        return keys.sorted().map { key in
            Double.random(in: 0..<1, using: &random) < removalShare
                ? .remove(key) : .put(row(key, version: .random(in: 0..<4, using: &random)))
        }
    }

    /// A tree does what a dictionary does, whatever the edits, and every node but the root stays at least
    /// half full. The tree before the edits is as it was.
    @Test(arguments: 0..<8 as Range<UInt64>)
    func aTreeHoldsWhatADictionaryDoes(seed: UInt64) async throws {
        var random = SeededGenerator(seed: seed)
        var space = try TreeSpace.make(blockCount: Self.blockCount)
        var tree = StoredTree<ChunkRow>(root: nil)
        var expected: [UInt64: ChunkRow] = [:]
        var tallest = 0

        for round in 0..<24 {
            let share = round % 8 < 5 ? 0.1 : 1.0
            let edits = Self.edits(keyCount: 4000, removalShare: share, using: &random)
            let before = (tree: tree, rows: expected)
            let most = try await tree.nodeCount(toApply: edits, in: space)
            let free = space.blocks.freeBlockCount
            tree = try await tree.applying(edits, in: &space)

            for edit in edits {
                switch edit {
                case .put(let row): expected[row.key] = row
                case .remove(let key): expected[key] = nil
                }
            }

            let rows = try await tree.allRows(in: space)
            #expect(rows == expected.values.sorted { $0.key < $1.key }, "round \(round)")
            #expect((free - space.blocks.freeBlockCount) / 2 <= most, "round \(round)")
            tallest = max(tallest, try await tree.levelCounts(in: space).count)

            let old = try await before.tree.allRows(in: space)
            #expect(old == before.rows.values.sorted { $0.key < $1.key }, "the tree before round \(round)")

            let key = UInt64.random(in: 0..<4000, using: &random)
            #expect(try await tree.row(key, in: space) == expected[key])
            #expect(
                try await tree.lastRow(before: key, in: space)
                    == expected.filter { $0.key < key }.max { $0.key < $1.key }?.value)
        }

        #expect(tallest > 1, "some tree had a level above its leaves")
    }

    @Test func aTreeOfThreeLevelsShrinksToNothingInOneEditOrInMany() async throws {
        var space = try TreeSpace.make(blockCount: Self.blockCount)
        let full = try await StoredTree<ChunkRow>(root: nil).applying(
            (0..<6000).map { .put(Self.row($0)) }, in: &space)
        #expect(try await full.levelCounts(in: space).count == 3)

        let removals = (0..<6000).map { TreeEdit<ChunkRow>.remove($0) }
        #expect(try await full.applying(removals, in: &space).root == nil)

        // All but what lies at one end, or on both sides of a hole: what is left of a whole branch is
        // less than one leaf, and has to find its neighbor under another.
        for kept in [0..<3 as Range<UInt64>, 5997..<6000, 2500..<2510, 0..<2490, 3500..<6000] {
            let edits = removals.filter { !kept.contains($0.key) }
            let most = try await full.nodeCount(toApply: edits, in: space)
            let free = space.blocks.freeBlockCount
            let left = try await full.applying(edits, in: &space)
            #expect(try await left.allRows(in: space).map { $0.key } == Array(kept))
            _ = try await left.levelCounts(in: space)
            #expect((free - space.blocks.freeBlockCount) / 2 <= most, "kept \(kept)")
        }

        for hole in [10..<4000 as Range<UInt64>, 2400..<2600, 100..<5950, 2480..<5999] {
            let most = try await full.nodeCount(toApply: removals.filter { hole.contains($0.key) }, in: space)
            let free = space.blocks.freeBlockCount
            let left = try await full.applying(removals.filter { hole.contains($0.key) }, in: &space)
            #expect(try await left.allRows(in: space).count == 6000 - hole.count)
            _ = try await left.levelCounts(in: space)
            #expect((free - space.blocks.freeBlockCount) / 2 <= most, "a hole at \(hole)")
        }
    }

    /// Cutting a tree off after a row leaves what removing every row after it would, for the price of a path.
    @Test(arguments: [1, 40, 71, 72, 150, 2600, 5041, 6000] as [UInt64])
    func aTreeEndsWithAnyOfItsRows(count: UInt64) async throws {
        var space = try TreeSpace.make(blockCount: Self.blockCount)
        var random = SeededGenerator(seed: count)
        let tree = try await StoredTree<ChunkRow>(root: nil).applying(
            (0..<count).map { .put(Self.row($0)) }, in: &space)
        let keys = [0, count / 2, count - 1] + (0..<40).map { _ in UInt64.random(in: 0..<count, using: &random) }

        for key in keys {
            let most = try await tree.nodeCount(toApply: [.remove(key)], in: space)
            let free = space.blocks.freeBlockCount
            let cut = try await tree.ending(with: Self.row(key, version: 9), in: &space)
            #expect((free - space.blocks.freeBlockCount) / 2 <= most, "ending with \(key)")
            #expect(
                try await cut.allRows(in: space) == (0..<key).map { Self.row($0) } + [Self.row(key, version: 9)])
            _ = try await cut.levelCounts(in: space)
        }

        #expect(try await tree.allRows(in: space).count == Int(count))
    }

    /// The bound the emergency reserve is made from: a path, and one neighbor for each node of it.
    @Test func removingOneRowWritesItsPathAndAtMostANeighborForEachNode() async throws {
        var space = try TreeSpace.make(blockCount: Self.blockCount)
        var tree = try await StoredTree<ChunkRow>(root: nil).applying(
            (0..<3000).map { .put(Self.row($0)) }, in: &space)
        let depth = try await tree.levelCounts(in: space).count
        var random = SeededGenerator(seed: 5)
        var most = 0

        for key in Array(0..<3000 as Range<UInt64>).shuffled(using: &random).prefix(1500) {
            let free = space.blocks.freeBlockCount
            tree = try await tree.applying([.remove(key)], in: &space)
            let written = (free - space.blocks.freeBlockCount) / 2
            most = max(most, written)
            #expect(written <= 2 * depth)
        }

        #expect(most > depth, "some removal joined two nodes")
    }

    @Test func editsThatChangeNothingWriteNothing() async throws {
        var space = try TreeSpace.make(blockCount: Self.blockCount)
        let tree = try await StoredTree<ChunkRow>(root: nil).applying(
            (0..<500).map { .put(Self.row(2 * $0)) }, in: &space)
        let free = space.blocks.freeBlockCount

        #expect(try await tree.applying([.remove(7), .put(Self.row(8)), .remove(2001)], in: &space) == tree)
        #expect(try await tree.applying([], in: &space) == tree)
        #expect(try await StoredTree<ChunkRow>(root: nil).applying([.remove(7)], in: &space).root == nil)
        #expect(space.blocks.freeBlockCount == free)
    }

    /// A node that is no part of the tree, though whole, is refused where it stands.
    @Test func aNodeOutOfItsPlaceIsDamage() async throws {
        var space = try TreeSpace.make(blockCount: Self.blockCount)
        let rows = (0..<71).map { Self.row($0) }
        let whole = try await space.place(TreeNode<ChunkRow>.leaf(rows).encoded())
        let short = try await space.place(TreeNode<ChunkRow>.leaf(Array(rows.prefix(34))).encoded())
        let mixed = try await space.place(TreeNode<ChunkRow>.leaf(rows.reversed()).encoded())
        let lone = try await space.place(
            TreeNode<ChunkRow>.branch(height: 1, [BranchRow(key: 0, child: whole)]).encoded())
        let misplaced: [(StoredLink, TreePosition<UInt64>)] = [
            (short, .below(height: 0, first: 0, end: nil)), (whole, .below(height: 0, first: 1, end: nil)),
            (whole, .below(height: 0, first: 0, end: 70)), (whole, .below(height: 1, first: 0, end: nil)),
            (mixed, .root), (lone, .root),
        ]

        _ = try await StoredTree<ChunkRow>.node(whole, at: .below(height: 0, first: 0, end: 71), in: space)
        _ = try await StoredTree<ChunkRow>.node(short, at: .root, in: space)

        for (link, position) in misplaced {
            await #expect(throws: StoreFailure.damaged(block: link.places.primary.block)) {
                try await StoredTree<ChunkRow>.node(link, at: position, in: space)
            }
        }

        await #expect(throws: StoreFailure.damaged(block: whole.places.primary.block)) {
            try await StoredTree<HistoryRow>.node(whole, at: .root, in: space)
        }
    }
}
