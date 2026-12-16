import StoreFormat
import Synchronization

/// A medium for a value of a gibibyte: a block whose words repeat takes a few bytes of memory, any other its
/// own. It keeps all it is given, and counts what it writes.
struct PackedMedium: StoreMedium {
    typealias Buffer = SimulatedMedium.Buffer

    /// One block.
    private enum Block {
        /// Runs of equal words, 64 bits each, in order.
        case runs([(word: UInt64, count: Int)])

        /// The bytes as they are.
        case bytes([UInt8])
    }

    /// The blocks, which those who share the medium see alike.
    private final class Blocks: Sendable {
        /// The blocks that were written, and how many times one was.
        let state = Mutex<(written: [Int: Block], writeCount: Int)>(([:], 0))
    }

    /// The most runs a block is kept as.
    private static let maximumRunCount = 8

    /// The bytes of a word.
    private static let wordByteCount = 8

    let blockCount: Int

    /// What was written.
    private let blocks = Blocks()

    /// How many blocks were written so far.
    var writeCount: Int { blocks.state.withLock { $0.writeCount } }

    /// A medium of `blockCount` blank blocks but for `first`, its first.
    init(blockCount: Int, first: [UInt8]) {
        self.blockCount = blockCount
        blocks.state.withLock { $0.written[0] = .bytes(first) }
    }

    func makeBuffer(blockCount: Int) throws(StoreFailure) -> Buffer {
        Buffer(bytes: [UInt8](repeating: 0, count: blockCount * StoreGeometry.blockByteCount))
    }

    func read(_ block: Int, into buffer: consuming Buffer) async throws(StoreFailure) -> Buffer {
        let found = blocks.state.withLock { state in
            (block..<block + buffer.blockCount).map { state.written[$0] ?? .runs([]) }
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(buffer.bytes.count)

        for one in found {
            switch one {
            case .bytes(let whole):
                bytes += whole
            case .runs(let runs):
                for (word, count) in runs {
                    for _ in 0..<count {
                        withUnsafeBytes(of: word) { bytes.append(contentsOf: $0) }
                    }
                }
            }

            let rest = bytes.count % StoreGeometry.blockByteCount
            let isBlank = if case .runs(let runs) = one { runs.isEmpty } else { false }
            precondition(rest == 0, "a block was packed wrong")
            bytes += isBlank ? [UInt8](repeating: 0, count: StoreGeometry.blockByteCount) : []
        }

        return Buffer(bytes: bytes)
    }

    func write(_ buffer: consuming Buffer, at block: Int) async throws(StoreFailure) -> Buffer {
        let packed = (0..<buffer.blockCount).map { Self.pack(buffer.bytes, at: $0 * StoreGeometry.blockByteCount) }

        blocks.state.withLock { state in
            for (index, one) in packed.enumerated() {
                state.written[block + index] = one
            }

            state.writeCount += packed.count
        }

        return buffer
    }

    func flush() async throws(StoreFailure) {}

    /// The block at `offset` in `bytes`.
    private static func pack(_ bytes: [UInt8], at offset: Int) -> Block {
        var runs: [(word: UInt64, count: Int)] = []

        for start in stride(from: offset, to: offset + StoreGeometry.blockByteCount, by: wordByteCount) {
            let word = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: start, as: UInt64.self) }

            if runs.last?.word == word {
                runs[runs.count - 1].count += 1
            } else if runs.count < maximumRunCount {
                runs.append((word, 1))
            } else {
                return .bytes(Array(bytes[offset..<offset + StoreGeometry.blockByteCount]))
            }
        }

        return .runs(runs)
    }
}
