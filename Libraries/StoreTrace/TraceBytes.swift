/// Bytes that a seed and a place say, so that nobody has to keep them to know what they should be.
public enum TraceBytes {
    /// How many bytes one number gives.
    private static let wordByteCount: UInt64 = 8

    /// What sets the numbers of one seed apart from the next one's.
    private static let seedFactor: UInt64 = 0x9e37_79b9_7f4a_7c15

    /// Fills the first `count` of `bytes` with those of `seed` from `offset` on.
    public static func fill(_ bytes: inout MutableSpan<UInt8>, count: Int, seed: UInt64, from offset: UInt64) {
        var index = 0

        while index < count {
            let place = offset + UInt64(index)
            var word = word(place / wordByteCount, seed: seed) >> (place % wordByteCount * 8)

            for _ in place % wordByteCount..<wordByteCount where index < count {
                bytes[index] = UInt8(truncatingIfNeeded: word)
                word >>= 8
                index += 1
            }
        }
    }

    /// Whether the bytes `range` of `bytes` are those of `seed` from `offset` on.
    public static func match(_ bytes: Span<UInt8>, _ range: Range<Int>, seed: UInt64, from offset: UInt64) -> Bool {
        var index = range.lowerBound

        while index < range.upperBound {
            let place = offset + UInt64(index - range.lowerBound)
            var word = word(place / wordByteCount, seed: seed) >> (place % wordByteCount * 8)

            for _ in place % wordByteCount..<wordByteCount where index < range.upperBound {
                guard bytes[index] == UInt8(truncatingIfNeeded: word) else {
                    return false
                }

                word >>= 8
                index += 1
            }
        }

        return true
    }

    /// `number` with its bits stirred (SplitMix64).
    static func mix(_ number: UInt64) -> UInt64 {
        var value = number
        value = (value ^ value >> 30) &* 0xbf58_476d_1ce4_e5b9
        value = (value ^ value >> 27) &* 0x94d0_49bb_1331_11eb
        return value ^ value >> 31
    }

    /// The eight bytes at eight times `index` of `seed`.
    private static func word(_ index: UInt64, seed: UInt64) -> UInt64 {
        mix(seed &* seedFactor &+ index)
    }
}
