import StoreFormat

/// The moment the power went during a run of a ``SimulatedDisk``: what was durable by then, and what
/// was not.
struct PowerLoss: Sendable {
    /// Where a torn write was cut: inside a superblock's numbers, inside its checksum, after a whole
    /// sector, which is more than any superblock takes, and inside the last.
    static let cuts = [20, 80, 512, 4000]

    /// Where a torn write is cut in a store of any size: at every field of a publication, at the sectors'
    /// ends and inside the block.
    static let fieldCuts = [1, 8, 64, 96, 112, 128, 168, 200, 216, 232, 264, 312, 330, 344, 512, 2048, 4000]

    /// The bytes of a sector, what a disk writes whole or not at all.
    private static let sectorByteCount = 512

    /// The blocks whose writes were flushed.
    private(set) var durable: SimulatedBlocks

    /// The writes that were answered, or about to be, and not flushed, in order.
    private(set) var unflushed: [(block: Int, bytes: [UInt8])] = []

    /// How many commits were answered.
    private(set) var answeredCommitCount = 0

    /// The moment after `events`, on a disk that held `blocks` before them. No bit went bad when `seesDamage` is
    /// false.
    init(after events: some Sequence<SimulatedDisk.Event>, on blocks: SimulatedBlocks, seesDamage: Bool = true) {
        durable = blocks

        for event in events {
            switch event {
            case .write(let block, let bytes):
                unflushed.append((block, bytes))
            case .flush:
                durable = disk(after: Array(repeating: .kept, count: unflushed.count))
                unflushed = []
            case .commitAnswered:
                answeredCommitCount += 1
            case .damage(let block) where seesDamage:
                // What a disk returns is bad, wherever it has it.
                if let index = unflushed.lastIndex(where: { $0.block == block }) {
                    unflushed[index].bytes = SimulatedDisk.flipped(unflushed[index].bytes, in: block)
                } else {
                    durable[block] = SimulatedDisk.flipped(durable[block], in: block)
                }
            case .damage:
                continue
            }
        }
    }

    /// Every choice of fates to try: each write lost, kept or torn at the first cut, in every
    /// combination, then each write torn at each other cut with the others kept, and with them lost.
    var fates: [[SimulatedDisk.Fate]] {
        var choices: [[SimulatedDisk.Fate]] = [[]]

        for _ in unflushed {
            choices = choices.flatMap { choice in
                [.lost, .kept, .torn(Self.cuts[0])].map { choice + [$0] }
            }
        }

        for index in unflushed.indices {
            for cut in Self.cuts.dropFirst() {
                for others in [SimulatedDisk.Fate.kept, .lost] {
                    var choice = Array(repeating: others, count: unflushed.count)
                    choice[index] = .torn(cut)
                    choices.append(choice)
                }
            }
        }

        return choices
    }

    /// The choices of fates to try where every combination would be too many: for one write or two, every
    /// one in which at most one is torn, and both torn alike; for more, all lost, all kept and `count`
    /// that `random` makes.
    func fates(count: Int, using random: inout SeededGenerator) -> [[SimulatedDisk.Fate]] {
        let torn = Self.fieldCuts.map { SimulatedDisk.Fate.torn($0) } + [.sectors(0b10), .sectors(0b1111_1110)]

        if unflushed.count == 2 {
            let plain = [SimulatedDisk.Fate.lost, .kept]
            let mixed = plain.flatMap { one in torn.flatMap { [[one, $0], [$0, one]] } }
            return plain.flatMap { first in plain.map { [first, $0] } } + mixed + torn.map { [$0, $0] }
        }

        if unflushed.count == 1 {
            return ([.lost, .kept] + torn).map { [$0] }
        }

        var choices = [SimulatedDisk.Fate.lost, .kept].map { Array(repeating: $0, count: unflushed.count) }

        guard !unflushed.isEmpty else {
            return [[]]
        }

        for _ in 0..<count {
            choices.append(
                unflushed.map { _ in
                    switch Int.random(in: 0..<4, using: &random) {
                    case 0: return .lost
                    case 1: return .kept
                    case 2: return .sectors(.random(in: 0...255, using: &random))
                    default: return torn[Int.random(in: 0..<torn.count, using: &random)]
                    }
                })
        }

        return choices
    }

    /// Counts `count` commits that were answered before the events began.
    mutating func answer(_ count: Int) {
        answeredCommitCount += count
    }

    /// The disk's blocks when the power comes back and each unflushed write met its fate.
    func disk(after fates: [SimulatedDisk.Fate]) -> SimulatedBlocks {
        var blocks = durable

        for (write, fate) in zip(unflushed, fates) {
            switch fate {
            case .lost:
                continue
            case .kept:
                blocks[write.block] = write.bytes
            case .torn(let cut):
                blocks[write.block] = Array(write.bytes[..<cut] + blocks[write.block][cut...])
            case .sectors(let kept):
                for sector in 0..<UInt8.bitWidth where kept & 1 << sector != 0 {
                    let range = sector * Self.sectorByteCount..<(sector + 1) * Self.sectorByteCount
                    blocks[write.block].replaceSubrange(range, with: write.bytes[range])
                }
            }
        }

        return blocks
    }
}
