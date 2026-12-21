/// The checksum IPv4, ICMP, TCP and UDP share: the ones' complement of the ones' complement sum of
/// 16-bit words (RFC 1071, section 1).
///
/// Parts of a packet are added one after another. Over bytes that include a right checksum, the
/// result is zero.
struct InternetChecksum {
    /// The sum so far, its carries not folded yet. A packet's 32768 words at most never overflow it.
    private var sum: UInt64 = 0

    /// The sum with its carries folded in, complemented: what the checksum's field holds.
    var value: UInt16 {
        var folded = sum

        while folded > UInt64(UInt16.max) {
            folded = folded & UInt64(UInt16.max) + folded >> UInt16.bitWidth
        }

        return ~UInt16(truncatingIfNeeded: folded)
    }

    /// Adds one word.
    mutating func add(_ word: UInt16) {
        sum += UInt64(word)
    }

    /// Adds the two words of an address.
    mutating func add(_ address: IPv4Address) {
        add(UInt16(truncatingIfNeeded: address.rawValue >> UInt16.bitWidth))
        add(UInt16(truncatingIfNeeded: address.rawValue))
    }

    /// Adds the words of `bytes`. An odd last byte counts as if a zero followed it, so only the last
    /// part of a packet may have one.
    mutating func add(_ bytes: Span<UInt8>) {
        let evenByteCount = bytes.count & ~1

        for offset in stride(from: 0, to: evenByteCount, by: 2) {
            add(bytes.networkOrder(at: offset, as: UInt16.self))
        }

        if evenByteCount < bytes.count {
            add(UInt16(bytes[evenByteCount]) << UInt8.bitWidth)
        }
    }
}
