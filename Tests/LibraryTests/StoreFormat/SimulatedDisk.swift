import StoreFormat
import Synchronization

/// A disk of the tests' own that tells what is in its cache from what is durable, notes everything it
/// is asked, and can refuse or forget.
///
/// A class, so that a test keeps the disk while a store lies on it.
final class SimulatedDisk: Sendable {
    /// One thing the disk was asked to do, or a mark the test set between them.
    enum Event {
        /// The bytes of one block were written.
        case write(block: Int, bytes: [UInt8])

        /// What was written before is durable.
        case flush

        /// The test was told that its commit is done.
        case commitAnswered

        /// One bit of the block went bad.
        case damage(block: Int)
    }

    /// What a loss of power made of one write that was not flushed.
    enum Fate: Equatable {
        /// The disk never got to it.
        case lost

        /// It is whole.
        case kept

        /// Its first bytes, this many, are there, and the block's old bytes after them.
        case torn(Int)

        /// Only these of its eight sectors are there, the first one's bit the lowest.
        case sectors(UInt8)
    }

    /// What the disk does besides its work.
    enum Manner {
        /// Its work alone.
        case faithful

        /// It answers every write, and keeps nothing it is given but in this block.
        case keepsOnly(block: Int)

        /// It answers the write of this number, from 0, counted by blocks, and does not keep it. It does the others.
        case forgets(write: Int)

        /// It refuses the request of this number, from 0, and does the others.
        case refuses(request: Int)

        /// It refuses consecutive requests, then works again.
        case refusesDuring(Range<Int>)

        /// It refuses the request of this number after the next flush, from 0, and does the others.
        case refusesAfterFlush(request: Int)

        /// It refuses to write these blocks, and does all else.
        case refusesToWrite(Range<Int>)

        /// It refuses to read these blocks, and does all else.
        case refusesToRead(Range<Int>)
    }

    /// What changes as the disk works.
    private struct State {
        /// The blocks as a read sees them.
        var blocks: SimulatedBlocks

        /// The blocks with a bad bit that were not written since.
        var damagedBlocks: Set<Int> = []

        /// Everything asked so far that changes the disk, one write for each block.
        var events: [Event] = []

        /// How many requests came.
        var requestCount = 0

        /// What the disk does besides its work.
        var manner: Manner
    }

    /// The disk's blocks and what it was asked.
    private let state: Mutex<State>

    /// The blocks as a read sees them, flushed or not.
    var blocks: SimulatedBlocks { state.withLock { $0.blocks } }

    /// The blocks with a bad bit that were not written since.
    var damagedBlocks: Set<Int> { state.withLock { $0.damagedBlocks } }

    /// The blocks as they would be read if no bit had gone bad.
    var soundBlocks: SimulatedBlocks {
        state.withLock { state in
            state.damagedBlocks.reduce(into: state.blocks) { $0[$1] = Self.flipped($0[$1], in: $1) }
        }
    }

    /// How many blocks the disk has.
    var blockCount: Int { state.withLock { $0.blocks.count } }

    /// Everything the disk was asked that changes it, in order.
    var events: [Event] { state.withLock { $0.events } }

    /// How many blocks were written.
    var writeCount: Int { events.reduce(0) { if case .write = $1 { $0 + 1 } else { $0 } } }

    /// What the disk does besides its work.
    var manner: Manner { state.withLock { $0.manner } }

    /// How many requests came.
    var requestCount: Int { state.withLock { $0.requestCount } }

    /// A disk that holds `blocks`, all durable, of which `damagedBlocks` have a bad bit.
    init(_ blocks: SimulatedBlocks, damagedBlocks: Set<Int> = [], manner: Manner = .faithful) {
        state = Mutex(State(blocks: blocks, damagedBlocks: damagedBlocks, manner: manner))
    }

    /// A blank disk of `blockCount` blocks.
    convenience init(blockCount: Int, manner: Manner = .faithful) {
        self.init(SimulatedBlocks(count: blockCount), manner: manner)
    }

    /// Has the disk behave as `manner` says from now on.
    func setManner(_ manner: Manner) {
        state.withLock { $0.manner = manner }
    }

    /// `bytes` of the block `block` with the one bit changed that goes bad there.
    static func flipped(_ bytes: [UInt8], in block: Int) -> [UInt8] {
        var bytes = bytes
        bytes[(block * 37) % StoreGeometry.blockByteCount] ^= 0x10
        return bytes
    }

    /// Returns ``events``, and forgets them.
    func takeEvents() -> [Event] {
        state.withLock { state in
            let events = state.events
            state.events = []
            return events
        }
    }

    /// Notes that the test was told its commit is done.
    func noteAnsweredCommit() {
        state.withLock { $0.events.append(.commitAnswered) }
    }

    /// The bytes of the `count` blocks from `block`.
    func read(_ block: Int, count: Int) throws(StoreFailure) -> [UInt8] {
        if case .refusesToRead(let blocks) = state.withLock({ $0.manner }), blocks.overlaps(block..<block + count) {
            throw .medium
        }

        return try request { state in
            // Not `joined()`, which goes byte by byte through code the tests' build does not optimize.
            var bytes: [UInt8] = []

            for one in block..<block + count {
                bytes.append(contentsOf: state.blocks[one])
            }

            return bytes
        }
    }

    /// Writes `bytes`, whole blocks, from `block` on.
    func write(_ bytes: [UInt8], at block: Int) throws(StoreFailure) {
        if case .refusesToWrite(let blocks) = state.withLock({ $0.manner }), blocks.contains(block) {
            throw .medium
        }

        try request { state in
            for index in 0..<bytes.count / StoreGeometry.blockByteCount {
                let start = index * StoreGeometry.blockByteCount
                let one = Array(bytes[start..<start + StoreGeometry.blockByteCount])

                if case .keepsOnly(let kept) = state.manner, kept != block + index {
                    continue
                }

                if case .forgets(let write) = state.manner {
                    state.manner = write > 0 ? .forgets(write: write - 1) : .faithful

                    if write == 0 {
                        continue
                    }
                }

                state.blocks[block + index] = one
                state.damagedBlocks.remove(block + index)
                state.events.append(.write(block: block + index, bytes: one))
            }
        }
    }

    /// Changes one bit of the block `block` behind the store's back, and changes it back the next time.
    func damage(_ block: Int) {
        state.withLock { state in
            state.blocks[block] = Self.flipped(state.blocks[block], in: block)
            state.damagedBlocks.formSymmetricDifference([block])
            state.events.append(.damage(block: block))
        }
    }

    /// Makes everything written before durable.
    func flush() throws(StoreFailure) {
        try request { state in
            state.events.append(.flush)

            if case .refusesAfterFlush(let request) = state.manner {
                state.manner = .refuses(request: state.requestCount + 1 + request)
            }
        }
    }

    /// Counts a request, and does `work` for it unless it is the one to refuse.
    private func request<Result: Sendable>(
        _ work: (inout sending State) -> sending Result
    ) throws(StoreFailure) -> Result {
        try state.withLock { state throws(StoreFailure) in
            defer { state.requestCount += 1 }

            if case .refuses(let refused) = state.manner, refused == state.requestCount {
                throw .medium
            }

            if case .refusesDuring(let requests) = state.manner, requests.contains(state.requestCount) {
                throw .medium
            }

            return work(&state)
        }
    }
}
