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
    }

    /// What a loss of power made of one write that was not flushed.
    enum Fate: Equatable {
        /// The disk never got to it.
        case lost

        /// It is whole.
        case kept

        /// Its first bytes, this many, are there, and the block's old bytes after them.
        case torn(Int)
    }

    /// What the disk does besides its work.
    enum Manner {
        /// Its work alone.
        case faithful

        /// It answers every write, and gives zeros to every read.
        case forgetful

        /// It refuses the request of this number, from 0, and does the others.
        case refuses(request: Int)
    }

    /// What changes as the disk works.
    private struct State {
        /// The blocks as a read sees them.
        var blocks: [[UInt8]]

        /// Everything asked so far that changes the disk, one write for each block.
        var events: [Event] = []

        /// How many requests came.
        var requestCount = 0

        /// What the disk does besides its work.
        var manner: Manner
    }

    /// A block of zeros.
    static var blankBlock: [UInt8] { [UInt8](repeating: 0, count: StoreGeometry.blockByteCount) }

    /// The disk's blocks and what it was asked.
    private let state: Mutex<State>

    /// The blocks as a read sees them, flushed or not.
    var blocks: [[UInt8]] { state.withLock { $0.blocks } }

    /// Everything the disk was asked that changes it, in order.
    var events: [Event] { state.withLock { $0.events } }

    /// How many requests came.
    var requestCount: Int { state.withLock { $0.requestCount } }

    /// A disk that holds `blocks`, all durable.
    init(_ blocks: [[UInt8]], manner: Manner = .faithful) {
        state = Mutex(State(blocks: blocks, manner: manner))
    }

    /// A blank disk of `blockCount` blocks.
    convenience init(blockCount: Int, manner: Manner = .faithful) {
        self.init(Array(repeating: Self.blankBlock, count: blockCount), manner: manner)
    }

    /// Notes that the test was told its commit is done.
    func noteAnsweredCommit() {
        state.withLock { $0.events.append(.commitAnswered) }
    }

    /// Opens the store on the disk.
    func openStore() async throws(StoreFailure) -> StoreLog<SimulatedMedium> {
        try await StoreLog.open(SimulatedMedium(disk: self))
    }

    /// The bytes of the `count` blocks from `block`.
    func read(_ block: Int, count: Int) throws(StoreFailure) -> [UInt8] {
        try request { state in
            if case .forgetful = state.manner {
                return [UInt8](repeating: 0, count: count * StoreGeometry.blockByteCount)
            }

            // Not `joined()`, which goes byte by byte through code the tests' build does not optimize.
            var bytes: [UInt8] = []

            for one in state.blocks[block..<block + count] {
                bytes.append(contentsOf: one)
            }

            return bytes
        }
    }

    /// Writes `bytes`, whole blocks, from `block` on.
    func write(_ bytes: [UInt8], at block: Int) throws(StoreFailure) {
        try request { state in
            for index in 0..<bytes.count / StoreGeometry.blockByteCount {
                let start = index * StoreGeometry.blockByteCount
                let one = Array(bytes[start..<start + StoreGeometry.blockByteCount])
                state.blocks[block + index] = one
                state.events.append(.write(block: block + index, bytes: one))
            }
        }
    }

    /// Makes everything written before durable.
    func flush() throws(StoreFailure) {
        try request { $0.events.append(.flush) }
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

            return work(&state)
        }
    }
}
