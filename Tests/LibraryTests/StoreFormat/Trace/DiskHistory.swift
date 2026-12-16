/// What a ``SimulatedDisk`` was asked during the last step of a trace, on the blocks that were durable before: all that
/// a loss of power in that step needs, however long the trace is.
struct DiskHistory {
    /// Whether the bits that went bad are bad in it.
    private let seesDamage: Bool

    /// The blocks that were durable before ``events``.
    private var blocks: SimulatedBlocks

    /// The writes that were not flushed when the step began, and what happened in it.
    private var events: [SimulatedDisk.Event] = []

    /// How many of ``events`` are from before the step.
    private var carriedCount = 0

    /// Nothing that happened on a disk that holds `blocks`, all durable.
    init(on blocks: SimulatedBlocks = SimulatedBlocks(count: 0), seesDamage: Bool = true) {
        self.blocks = blocks
        self.seesDamage = seesDamage
    }

    /// Adds `events`, those of the next step, and forgets the one before.
    mutating func add(_ events: [SimulatedDisk.Event]) {
        let last = loss(after: self.events.count)
        blocks = last.durable
        self.events = last.unflushed.map { .write(block: $0.block, bytes: $0.bytes) } + events
        carriedCount = last.unflushed.count
    }

    /// Any moment of the last step, as how many events there were by then.
    func anyMoment(using random: inout SeededGenerator) -> Int {
        Int.random(in: carriedCount...events.count, using: &random)
    }

    /// A loss of power when there were `count` events.
    func loss(after count: Int) -> PowerLoss {
        PowerLoss(after: events.prefix(count), on: blocks, seesDamage: seesDamage)
    }
}
