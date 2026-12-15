import Testing

@testable import StoreFormat

/// Objects that link to each other in any way that has no circle, each where a test wants it, in a store's
/// own format.
struct StoredGraph {
    /// The objects, each after those it links to.
    private(set) var objects: [StoredLink] = []

    /// Which objects each links to.
    private(set) var links: [[Int]] = []

    /// The disk they lie on.
    let disk: SimulatedDisk

    /// Where everything lies on it.
    let layout: StoreLayout

    /// The blocks in use.
    private var taken: Set<Int> = []

    /// No objects on a blank disk of `blockCount` blocks.
    init(blockCount: Int) throws {
        disk = SimulatedDisk(blockCount: blockCount)
        layout = try #require(StoreLayout(blockCount: blockCount))
    }

    /// The objects and their disk as a walk finds them, with room for the marks of `pageLimit` zones in
    /// memory.
    func space(pageLimit: Int) -> ObjectSpace<SimulatedMedium> {
        var space = ObjectSpace(
            medium: SimulatedMedium(disk: disk), layout: layout,
            blocks: BlockMap(layout: layout, current: .initial, previous: .initial))
        space.marks = BlockMarks(layout: layout, pass: 1, pageLimit: pageLimit)
        return space
    }

    /// Adds an object that links to the objects `children`, with `payload`, at a block that `random` finds,
    /// or at `block`.
    mutating func add(
        linkingTo children: [Int],
        payload: [UInt8] = [],
        at block: Int? = nil,
        using random: inout SeededGenerator
    ) throws {
        let contents = try ObjectContents(
            schema: SampleDocument.schema, links: children.map { objects[$0].digest }, payload: payload)
        let header = contents.header
        var first = block ?? 0

        while block == nil {
            first = Int.random(in: layout.pool.lowerBound..<layout.pool.upperBound - header.blockCount, using: &random)
            let isInOneZone =
                first / StoreLayout.zoneBlockCount == (first + header.blockCount - 1) / StoreLayout.zoneBlockCount

            if isInOneZone, taken.isDisjoint(with: first..<first + header.blockCount) {
                break
            }
        }

        taken.formUnion(first..<first + header.blockCount)
        let places = LocationPair(
            primary: Locator(block: first, blockCount: header.blockCount, hasLinks: !children.isEmpty))
        var bytes = [UInt8](repeating: 0, count: header.blockCount * StoreGeometry.blockByteCount)
        var span = bytes.mutableSpan
        contents.store(into: &span)
        ObjectSeal.store(places, links: children.map { objects[$0].places }, after: header, into: &span)
        let digest = SHA256.digest(of: span.span.extracting(0..<header.objectByteCount))
        try disk.write(bytes, at: first)
        objects.append(StoredLink(digest: digest, places: places))
        links.append(children)
    }

    /// Which objects are reached from `roots`.
    func reached(from roots: [Int]) -> Set<Int> {
        var found: Set<Int> = []
        var left = roots

        while let next = left.popLast() {
            if found.insert(next).inserted {
                left += links[next]
            }
        }

        return found
    }

    /// The blocks of the objects `indices`.
    func blocks(of indices: some Sequence<Int>) -> Set<Int> {
        indices.reduce(into: []) { $0.formUnion(objects[$1].places.primary.blocks) }
    }
}

extension ObjectSpace where Medium == SimulatedMedium {
    /// Every block that is marked to stay. No mark may be left that is not final.
    mutating func protectedBlocks() async throws -> Set<Int> {
        var blocks: Set<Int> = []

        for zone in 0..<layout.zoneCount {
            let page = try #require(try await marks?.page(ofZone: zone, on: medium))
            #expect(page.isSettled)

            for (index, word) in page.occupied.enumerated() where word != 0 {
                for bit in 0..<MarkPage.wordBitCount where word & 1 << bit != 0 {
                    blocks.insert(zone * StoreLayout.zoneBlockCount + index * MarkPage.wordBitCount + bit)
                }
            }
        }

        return blocks
    }
}
