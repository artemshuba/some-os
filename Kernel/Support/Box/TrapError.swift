/// Why the kernel refused a box's request. A refused call returns the negated code in x0, so a
/// box tells a refusal from a result by its sign.
public enum TrapError: Int64, Error, Sendable {
    /// x8 names no call.
    case unknownCall = 1

    /// The handle names no capability the box holds, or one of the wrong kind.
    case badHandle = 2

    /// The address range is not the box's memory, or not memory the call may use that way.
    case badAddress = 3

    /// The box's budget of page frames is spent.
    case noMemory = 4

    /// The next line of input was too long and was thrown away. The call after this one reads on.
    case lineDiscarded = 5

    /// Nothing was written, because nobody is left to read it. Nor will anything be, ever again.
    case readerGone = 6

    /// What x0 holds for this refusal: the code, negated, as a 64-bit pattern.
    public var registerValue: UInt64 {
        UInt64(bitPattern: -rawValue)
    }
}
