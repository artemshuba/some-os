/// What sizes and places the numbers of a ``TraceStep`` stand for.
enum TraceShape {
    /// Where a run of bytes lies in a large value.
    struct Run {
        /// Its first byte's place.
        let offset: UInt64

        /// How many bytes there are.
        let count: Int
    }

    /// The bit that has a document link to another.
    static let linkBit: UInt32 = 0b1000

    /// The bits that choose how large a document is.
    private static let sizeMask: UInt32 = 0b111

    /// The bytes of a document: five of eight fit in a block, two take a few, and one may take as many as an object
    /// has.
    private static let smallByteCount: UInt32 = 3_500
    private static let mediumByteCount: UInt32 = 12_000
    private static let largestByteCount: UInt32 = 60_000

    /// The most bytes a large value comes to have, more than three pieces.
    private static let maximumLargeByteCount: UInt64 = 210_000

    /// The most bytes one call writes: a piece.
    private static let maximumRunByteCount: UInt64 = 65_424

    /// The most bytes of every other run.
    private static let shortRunByteCount: UInt64 = 6_000

    /// How many bytes the document has that `choice` is for.
    static func documentByteCount(_ choice: UInt32) -> Int {
        let size = choice >> 4

        switch choice & sizeMask {
        case 0..<5: return Int(size % smallByteCount)
        case 5, 6: return Int(size % mediumByteCount)
        default: return Int(size % largestByteCount)
        }
    }

    /// The run that `choice` is for, in a value of `byteCount` bytes: from any place of it on, its end included.
    static func run(_ choice: UInt32, in byteCount: UInt64) -> Run {
        let number = TraceBytes.mix(UInt64(choice))
        let offset = min(UInt64(choice) % (byteCount + 1), maximumLargeByteCount)
        let longest = choice.isMultiple(of: 2) ? maximumRunByteCount : shortRunByteCount
        return Run(offset: offset, count: Int(number % (min(longest, maximumLargeByteCount - offset) + 1)))
    }
}
