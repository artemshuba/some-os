/// The words a box's program starts with, laid out as C's `argc` and `argv` in the box's own memory.
///
/// The layout is one record at the top of the box's stack: ``pointerCount`` pointers of 64 bits,
/// little-endian, the list ended by a null one, then ``stringByteCount`` bytes for the words, each
/// ended by a NUL. What is not used is zero. The pointers are the box's addresses, so they mean
/// nothing to anyone else. The stack starts at the record's base and grows down, away from it, so the
/// words live as long as the box.
///
/// Part of the box's entry interface, with `Runtime/Swift/start.c` on the other side: x1 holds the
/// count and x2 the address of the list, and x0 keeps the program's own word.
public struct BoxArguments: ByteSource, Sendable {
    /// How many pointers the record has: nine words and the null that ends them.
    public static let pointerCount = 10

    /// How many bytes the record has for the words and their terminators.
    public static let stringByteCount = 96

    /// The record's size: a multiple of 16, the alignment AArch64 asks of the stack pointer.
    public static let recordByteCount = pointerCount * MemoryLayout<UInt64>.size + stringByteCount

    /// Where the record lies: the last bytes of the stack.
    public static let record =
        VirtualAddress(BoxLayout.stack.upperBound.rawValue - UInt64(recordByteCount))..<BoxLayout.stack.upperBound

    /// How many words there are: `argc`.
    public let count: Int

    /// The record's bytes.
    private let bytes: [UInt8]

    /// The record's size, as a source of bytes.
    public var byteCount: Int { bytes.count }

    /// The record for `words`, the program's name first; nil when there are too many, they do not fit
    /// with their terminators, or one holds a NUL, which would end it early.
    public init?(_ words: [[UInt8]]) {
        guard words.count < Self.pointerCount else {
            return nil
        }

        var pointers: [UInt8] = []
        var strings: [UInt8] = []
        let stringsStart = Self.record.lowerBound.rawValue + UInt64(Self.recordByteCount - Self.stringByteCount)

        for word in words {
            // Compared by what is left, so no length can overflow the sum.
            guard !word.contains(0), word.count < Self.stringByteCount - strings.count else {
                return nil
            }

            let address = stringsStart + UInt64(strings.count)

            for shift in stride(from: 0, to: UInt64.bitWidth, by: UInt8.bitWidth) {
                pointers.append(UInt8(truncatingIfNeeded: address >> UInt64(shift)))
            }

            strings += word
            strings.append(0)
        }

        // The zeroes after the last pointer include the null one that ends the list.
        pointers += [UInt8](repeating: 0, count: Self.recordByteCount - Self.stringByteCount - pointers.count)
        strings += [UInt8](repeating: 0, count: Self.stringByteCount - strings.count)
        count = words.count
        bytes = pointers + strings
    }

    public func byte(at offset: Int) -> UInt8 {
        bytes[offset]
    }
}
