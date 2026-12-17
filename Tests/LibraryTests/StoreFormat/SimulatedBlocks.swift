import StoreFormat

/// The blocks of a simulated disk, of which only the ones ever written take memory, so that it may be as
/// large as a real one.
struct SimulatedBlocks: Equatable, Sendable {
    /// A block of zeros, what every block holds until it is written.
    static let blank = [UInt8](repeating: 0, count: StoreGeometry.blockByteCount)

    /// How many blocks there are.
    let count: Int

    /// The blocks that were written.
    private(set) var written: [Int: [UInt8]] = [:]

    /// `count` blank blocks.
    init(count: Int) {
        self.count = count
    }

    /// The bytes of block `block`.
    subscript(block: Int) -> [UInt8] {
        get {
            precondition(block >= 0 && block < count, "a block outside the disk is read")
            return written[block] ?? Self.blank
        }
        set {
            precondition(block >= 0 && block < count, "a block outside the disk is written")
            written[block] = newValue
        }
    }

    /// Compares the full images. A failed expectation prints the differing block numbers alone
    /// because printing both disks for each damaged block can take gigabytes.
    func difference(from expected: SimulatedBlocks) -> String? {
        guard self != expected else {
            return nil
        }

        let all = Set(written.keys).union(expected.written.keys)
        let changed = all.filter { written[$0] != expected.written[$0] }.sorted()
        return "\(count) blocks, expected \(expected.count), differing blocks \(changed)"
    }

    /// The first `count` blocks alone.
    func cut(to count: Int) -> SimulatedBlocks {
        var blocks = SimulatedBlocks(count: count)
        blocks.written = written.filter { $0.key < count }
        return blocks
    }
}
