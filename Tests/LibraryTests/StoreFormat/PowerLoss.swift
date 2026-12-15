import StoreFormat

/// The moment the power went during a run of a ``SimulatedDisk``: what was durable by then, and what
/// was not.
struct PowerLoss: Sendable {
    /// Where a torn write was cut: inside a superblock's numbers, inside its checksum, after a whole
    /// sector, which is more than any superblock takes, and inside the last.
    static let cuts = [20, 80, 512, 4000]

    /// The blocks whose writes were flushed.
    private(set) var durable: [[UInt8]]

    /// The writes that were answered, or about to be, and not flushed, in order.
    private(set) var unflushed: [(block: Int, bytes: [UInt8])] = []

    /// How many commits were answered.
    private(set) var answeredCommitCount = 0

    /// The moment after `events`, on a disk that held `blocks` before them.
    init(after events: some Sequence<SimulatedDisk.Event>, on blocks: [[UInt8]]) {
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

    /// The disk's blocks when the power comes back and each unflushed write met its fate.
    func disk(after fates: [SimulatedDisk.Fate]) -> [[UInt8]] {
        var blocks = durable

        for (write, fate) in zip(unflushed, fates) {
            switch fate {
            case .lost:
                continue
            case .kept:
                blocks[write.block] = write.bytes
            case .torn(let cut):
                blocks[write.block] = Array(write.bytes[..<cut] + blocks[write.block][cut...])
            }
        }

        return blocks
    }
}
