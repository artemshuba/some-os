/// Numbers that look random and are the same for the same seed (xorshift64).
struct RandomBytes {
    /// What the next number is made from, never zero.
    private var state: UInt64

    /// The numbers of `seed`, which is not zero.
    init(seed: UInt64) {
        state = seed
    }

    /// A number from zero up to `limit`, which it never is.
    mutating func next(below limit: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state >> 33) % limit
    }

    /// `count` bytes.
    mutating func bytes(_ count: Int) -> [UInt8] {
        (0..<count).map { _ in UInt8(next(below: 256)) }
    }
}
