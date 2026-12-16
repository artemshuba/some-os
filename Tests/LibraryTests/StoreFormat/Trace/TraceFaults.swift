/// What goes wrong in a trace on a ``SimulatedDisk``, and what a loss of power needs to know of the steps before.
struct TraceFaults {
    /// How often what happened: a run that nothing happens in shows nothing.
    struct Counts: Equatable {
        /// Losses of power, and the ones in the middle of a step's writes.
        var lossCount = 0, midwayLossCount = 0

        /// Requests that the disk refused.
        var refusalCount = 0

        /// Copies that went bad.
        var damageCount = 0

        /// Copies that were written again.
        var repairCount = 0

        /// Cycles and scrubs that came to their ends.
        var cycleCount = 0, scrubCount = 0

        /// Stops of the collector while a scrub was under way.
        var scrubStopCount = 0

        /// Things destroyed, and how many of those stores did not open.
        var destructionCount = 0, closedCount = 0

        /// Reads that were refused on what was destroyed.
        var unreadableCount = 0

        /// Every number above.
        var counts: [Int] {
            [
                lossCount, midwayLossCount, refusalCount, damageCount, repairCount, cycleCount, scrubCount,
                scrubStopCount, destructionCount, closedCount, unreadableCount,
            ]
        }

        /// Adds what `other` counted.
        mutating func add(_ other: Counts) {
            lossCount += other.lossCount
            midwayLossCount += other.midwayLossCount
            refusalCount += other.refusalCount
            damageCount += other.damageCount
            repairCount += other.repairCount
            cycleCount += other.cycleCount
            scrubCount += other.scrubCount
            scrubStopCount += other.scrubStopCount
            destructionCount += other.destructionCount
            closedCount += other.closedCount
            unreadableCount += other.unreadableCount
        }
    }

    /// How often what happened.
    var counts = Counts()

    /// Whether something was destroyed on the disk, or a copy is bad while the disk refuses a request: then what is
    /// read may be damaged, and the store has to say so.
    var explainsDamage = false

    /// How many requests had been refused when the scrub under way began.
    private var earlierRefusalCount = 0

    /// Whether the disk refused a request of the scrub under way: what it could not read is lost to it.
    var hasRefusedScrub: Bool { counts.refusalCount > earlierRefusalCount }

    /// The request to refuse in the next step, from its first one or from the first after a flush; nil when none is.
    private var refusal: (request: Int, isAfterFlush: Bool)?

    /// What the disk was asked lately, and the same had no bit gone bad: where the two differ after a loss of power,
    /// a block is bad.
    private var history = DiskHistory(), soundHistory = DiskHistory(seesDamage: false)

    /// Every block that ever went bad.
    private var damagedBlocks: Set<Int> = []

    /// Whether the disk keeps nothing for sure that it was told to: what a trace has to find out.
    private let forgetsFlushes: Bool

    /// Nothing went wrong yet, on a disk that does as it says unless `forgetsFlushes` is true.
    init(forgetsFlushes: Bool = false) {
        self.forgetsFlushes = forgetsFlushes
    }

    /// Notes that nothing happened on `disk` yet.
    mutating func start(on disk: SimulatedDisk) {
        _ = disk.takeEvents()
        damagedBlocks = disk.damagedBlocks
        history = DiskHistory(on: disk.blocks)
        soundHistory = DiskHistory(on: disk.soundBlocks, seesDamage: false)
        explainsDamage = false
    }

    /// Notes that a step on `disk` begins, in which the disk refuses what ``refuse(_:afterFlush:)`` was told last.
    mutating func startStep(on disk: SimulatedDisk) {
        endRefusal(on: disk)
        let events = disk.takeEvents().filter { !(forgetsFlushes && $0.isFlush) }
        damagedBlocks.formUnion(disk.damagedBlocks)
        history.add(events)
        soundHistory.add(events)
        let refusal = refusal.take()
        explainsDamage = refusal != nil && !disk.damagedBlocks.isEmpty

        if let refusal {
            disk.setManner(
                refusal.isAfterFlush
                    ? .refusesAfterFlush(request: refusal.request)
                    : .refuses(request: disk.requestCount + refusal.request))
        }
    }

    /// Whether `disk` refused a request since the step began.
    func hasRefused(on disk: SimulatedDisk) -> Bool {
        guard case .refuses(let request) = disk.manner else {
            return false
        }

        return disk.requestCount > request
    }

    /// Has `disk` refuse nothing any more.
    mutating func endRefusal(on disk: SimulatedDisk) {
        counts.refusalCount += hasRefused(on: disk) ? 1 : 0

        disk.setManner(.faithful)
        explainsDamage = false
    }

    /// Has the disk refuse request `request` of the next step, or the one of that number after its first flush.
    mutating func refuse(_ request: Int, afterFlush isAfterFlush: Bool) {
        refusal = (request, isAfterFlush)
    }

    /// Notes that a scrub begins.
    mutating func startScrub() {
        earlierRefusalCount = counts.refusalCount
    }

    /// The disk when the power went during the step before this one and came back, as `choice` says, and whether it
    /// went before that step was answered.
    mutating func losePower(_ choice: UInt64) -> (disk: SimulatedDisk, lacksLastStep: Bool) {
        var random = SeededGenerator(seed: choice)
        let count = history.anyMoment(using: &random)
        let loss = history.loss(after: count)
        let choices = loss.fates(count: 2, using: &random)
        let fates = choices[Int.random(in: 0..<choices.count, using: &random)]
        let blocks = loss.disk(after: fates)
        let soundBlocks = soundHistory.loss(after: count).disk(after: fates)
        let damagedBlocks = damagedBlocks.filter { blocks[$0] != soundBlocks[$0] }
        counts.lossCount += 1
        counts.midwayLossCount += loss.unflushed.isEmpty ? 0 : 1
        return (SimulatedDisk(blocks, damagedBlocks: damagedBlocks), loss.answeredCommitCount == 0)
    }
}

extension SimulatedDisk.Event {
    /// Whether the disk was told to keep what it has.
    fileprivate var isFlush: Bool {
        guard case .flush = self else {
            return false
        }

        return true
    }
}
