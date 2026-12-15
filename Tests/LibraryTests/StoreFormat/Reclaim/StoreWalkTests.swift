import Testing

@testable import StoreFormat

/// Following links through graphs of every shape, with little memory, against the set of what is reached.
struct StoreWalkTests {
    /// Three zones and a part of one.
    private static let blockCount = 100_000

    /// How many objects a walk may have on the way: one, two, some, and what it has in a store.
    private static let objectCounts = [1, 2, 8, 64]

    /// The limits of a walk with `objectCount` objects on the way, and links of one of them in memory, or of
    /// all.
    private static func limits(_ objectCount: Int, keepsAllLinks: Bool) -> StoreWalk.Limits {
        StoreWalk.Limits(objectCount: objectCount, linkCount: keepsAllLinks ? 4096 : 1)
    }

    /// A graph of `count` objects, many of them shared, some equal to others, of one block to three.
    private static func graph(of count: Int, using random: inout SeededGenerator) throws -> StoredGraph {
        var graph = try StoredGraph(blockCount: blockCount)

        for index in 0..<count {
            let children = (0..<Int.random(in: 0..<6, using: &random)).map { _ in
                Int.random(in: 0..<max(1, index), using: &random)
            }
            let payload = [UInt8](
                repeating: .random(in: 0..<3, using: &random), count: Int.random(in: 0..<3, using: &random) * 4000)
            try graph.add(linkingTo: index == 0 ? [] : children, payload: payload, using: &random)
        }

        return graph
    }

    /// Walks from `root` to the end in `space`, and returns what it took.
    @discardableResult
    private static func walk<Medium: StoreMedium & ~Copyable>(
        from root: StoredLink,
        marking mark: BlockMark = .protected,
        limits: StoreWalk.Limits,
        in space: inout ObjectSpace<Medium>
    ) async throws -> StoreWalk {
        var walk = StoreWalk(marking: mark, limits: limits)
        try await walk.begin(at: root, as: .value, in: &space)

        while !walk.isDone {
            try await walk.step(in: &space)
        }

        return walk
    }

    @Test(arguments: objectCounts, [true, false])
    func aWalkFindsWhatIsReachedAndNothingElse(objectCount: Int, keepsAllLinks: Bool) async throws {
        let limits = Self.limits(objectCount, keepsAllLinks: keepsAllLinks)

        for seed in 0..<40 as Range<UInt64> {
            var random = SeededGenerator(seed: seed)
            let graph = try Self.graph(of: 60, using: &random)
            let roots = (0..<3).map { _ in Int.random(in: 0..<60, using: &random) }

            // All pages of marks in memory, and one alone.
            for pageLimit in [4, 1] {
                var space = graph.space(pageLimit: pageLimit)
                var foundCount = 0

                for root in roots {
                    foundCount += try await Self.walk(from: graph.objects[root], limits: limits, in: &space)
                        .foundBlockCount
                }

                let expected = graph.blocks(of: graph.reached(from: roots))
                #expect(try await space.protectedBlocks() == expected, "seed \(seed), \(pageLimit) pages")
                #expect(foundCount == expected.count)
                #expect(ReachedBlocks(from: roots.map { graph.objects[$0] }, on: graph.disk.blocks).blocks == expected)
            }
        }
    }

    /// The longest way down there is, in a store where the walk keeps 64 objects of it: an object is read
    /// twice, not once for each one above it.
    @Test(arguments: [(100_000, false), (20_000, true)])
    func aLongChainIsReadAFewTimes(count: Int, isBackwards: Bool) async throws {
        let layout = try #require(StoreLayout(blockCount: 130_000))
        let medium = try ChainMedium(of: count, in: layout, isBackwards: isBackwards)
        let last = medium.last
        var space = ObjectSpace(
            medium: medium, layout: layout,
            blocks: BlockMap(layout: layout, current: .initial, previous: .initial))
        space.marks = BlockMarks(layout: layout, pass: 1, pageLimit: 5)
        let walk = try await Self.walk(from: last, limits: StoreWalk.Limits(), in: &space)
        #expect(walk.foundBlockCount == count)
        #expect(walk.readCount <= 2 * count, "\(walk.readCount) reads")
    }

    @Test(arguments: objectCounts)
    func deepChainsAreReadAFewTimesWhateverTheMemory(objectCount: Int) async throws {
        let layout = try #require(StoreLayout(blockCount: 8_000))

        for count in [513, 5_000] {
            let medium = try ChainMedium(of: count, in: layout, isBackwards: false)
            let last = medium.last
            var space = ObjectSpace(
                medium: medium, layout: layout,
                blocks: BlockMap(layout: layout, current: .initial, previous: .initial))
            space.marks = BlockMarks(layout: layout, pass: 1, pageLimit: 1)
            let limits = Self.limits(objectCount, keepsAllLinks: false)
            let walk = try await Self.walk(from: last, limits: limits, in: &space)
            #expect(walk.foundBlockCount == count && walk.readCount < 4 * count, "\(count): \(walk.readCount) reads")
        }
    }

    @Test(arguments: objectCounts)
    func whatIsTriedIsMarkedForTheTimeBeing(objectCount: Int) async throws {
        var random = SeededGenerator(seed: 5)
        let graph = try Self.graph(of: 60, using: &random)
        var space = graph.space(pageLimit: 1)
        let limits = Self.limits(objectCount, keepsAllLinks: true)
        try await Self.walk(from: graph.objects[30], limits: limits, in: &space)
        let protected = graph.reached(from: [30])
        space.marks?.forgetTouched()
        let walk = try await Self.walk(from: graph.objects[59], marking: .tentative, limits: limits, in: &space)
        let more = graph.reached(from: [59]).subtracting(protected)
        #expect(!more.isEmpty && walk.foundBlockCount == graph.blocks(of: more).count)

        for block in graph.blocks(of: more) {
            #expect(try await space.marks?.mark(of: block, on: space.medium) == .tentative)
        }

        for zone in 0..<graph.layout.zoneCount where space.marks?.touched.contains(zone) == true {
            try await space.marks?.settleTentative(inZone: zone, isAccepted: false, on: space.medium)
        }

        #expect(try await space.protectedBlocks() == graph.blocks(of: protected))
    }

    /// The second object's link names the first one by another digest than the first one's blocks have.
    @Test func anObjectThatIsNotWhatItsParentSaysEndsTheWalk() async throws {
        var random = SeededGenerator(seed: 1)
        var graph = try StoredGraph(blockCount: Self.blockCount)
        try graph.add(linkingTo: [], using: &random)
        try graph.add(linkingTo: [0], payload: [1], using: &random)
        let before = try graph.disk.read(graph.objects[1].places.primary.block, count: 1)
        try graph.add(linkingTo: [1], using: &random)

        // Whole, with a seal of its own, where the other was: only its digest tells.
        let block = graph.objects[1].places.primary.block
        try graph.add(linkingTo: [0], payload: [2], at: block, using: &random)
        var space = graph.space(pageLimit: 4)
        await #expect(throws: StoreFailure.damaged(block: block)) {
            try await Self.walk(from: graph.objects[2], limits: StoreWalk.Limits(), in: &space)
        }

        try graph.disk.write(before, at: block)
        var whole = graph.space(pageLimit: 4)
        try await Self.walk(from: graph.objects[2], limits: StoreWalk.Limits(), in: &whole)
    }

    /// An object left pending is read again by its block alone: what it is then is what its seal says, be it
    /// other bytes or a whole object that belongs elsewhere.
    @Test(arguments: [false, true])
    func anObjectThatChangedWhileItWaitedEndsTheWalk(isAnotherObject: Bool) async throws {
        let count = 40
        var random = SeededGenerator(seed: 1)
        var graph = try StoredGraph(blockCount: Self.blockCount)

        for index in 0..<count {
            try graph.add(linkingTo: index == 0 ? [] : [index - 1], using: &random)
        }

        var space = graph.space(pageLimit: 4)
        var walk = StoreWalk(marking: .protected, limits: Self.limits(1, keepsAllLinks: true))
        try await walk.begin(at: graph.objects[count - 1], as: .value, in: &space)

        for _ in 0..<count / 2 {
            try await walk.step(in: &space)
        }

        let block = graph.objects[count - 2].places.primary.block
        let other = graph.objects[count - 3].places.primary.block
        var bytes = try graph.disk.read(isAnotherObject ? other : block, count: 1)
        bytes[70] ^= isAnotherObject ? 0 : 1
        try graph.disk.write(bytes, at: block)

        await #expect(throws: StoreFailure.damaged(block: block)) {
            while !walk.isDone {
                try await walk.step(in: &space)
            }
        }
    }

    @Test func anObjectOfAnotherKindThanItsPlaceSaysEndsTheWalk() async throws {
        var random = SeededGenerator(seed: 1)
        var graph = try StoredGraph(blockCount: Self.blockCount)
        try graph.add(linkingTo: [], using: &random)
        try graph.add(linkingTo: [0], using: &random)
        var space = graph.space(pageLimit: 4)
        var walk = StoreWalk(marking: .protected, limits: StoreWalk.Limits())
        try await walk.begin(at: graph.objects[1], as: .entries, in: &space)

        await #expect(throws: StoreFailure.damaged(block: graph.objects[1].places.primary.block)) {
            try await walk.step(in: &space)
        }
    }

    @Test func aLinkOutOfThePoolEndsTheWalk() async throws {
        let graph = try StoredGraph(blockCount: Self.blockCount)
        var space = graph.space(pageLimit: 4)
        let link = StoredLink(
            digest: TreeSpace.link(1).digest,
            places: LocationPair(primary: Locator(block: 1, blockCount: 1, hasLinks: false)))
        await #expect(throws: StoreFailure.damaged(block: 1)) {
            try await Self.walk(from: link, limits: StoreWalk.Limits(), in: &space)
        }
    }
}
