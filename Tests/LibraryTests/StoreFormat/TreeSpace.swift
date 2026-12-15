import Testing

@testable import StoreFormat

/// Free blocks for trees alone, with no store around them.
enum TreeSpace {
    /// A space of `blockCount` blocks on a blank simulated disk.
    static func make(blockCount: Int) throws -> ObjectSpace<SimulatedMedium> {
        let layout = try #require(StoreLayout(blockCount: blockCount))
        let medium = SimulatedMedium(disk: SimulatedDisk(blockCount: blockCount))
        return ObjectSpace(
            medium: medium, layout: layout, blocks: BlockMap(layout: layout, current: .initial, previous: .initial))
    }

    /// A link to an object nobody reads, which differs for each `number`.
    static func link(_ number: UInt64) -> StoredLink {
        let digest = withUnsafeBytes(of: number.littleEndian) { SHA256.digest(of: Array($0).span) }
        let block = Int(number % 1000) + 1000
        return StoredLink(
            digest: digest, places: LocationPair(primary: Locator(block: block, blockCount: 1, hasLinks: false)))
    }
}

extension StoredTree {
    /// Every row of the tree, leaf by leaf.
    func allRows(in space: borrowing ObjectSpace<SimulatedMedium>) async throws -> [Row] {
        var rows: [Row] = []

        while true {
            let next = try await self.rows(after: rows.last?.key, in: space)

            guard !next.isEmpty else {
                return rows
            }

            rows += next
        }
    }

    /// How many nodes the tree has at each level, the leaves first, each found as full and as ordered as
    /// the format asks.
    func levelCounts(in space: borrowing ObjectSpace<SimulatedMedium>) async throws -> [Int] {
        var counts: [Int] = []
        var level: [(StoredLink, TreePosition<Row.Key>)] = root.map { [($0, .root)] } ?? []

        while !level.isEmpty {
            var below: [(StoredLink, TreePosition<Row.Key>)] = []

            for (link, position) in level {
                if case .branch(let height, let children) = try await Self.node(link, at: position, in: space) {
                    for index in children.indices {
                        below.append((children[index].child, position.child(index, of: children, height: height)))
                    }
                }
            }

            counts.insert(level.count, at: 0)
            level = below
        }

        return counts
    }
}
