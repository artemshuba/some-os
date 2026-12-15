/// The SHA-256 hash (FIPS 180-4), taken over spans of bytes one after another.
///
/// Plain Swift, with no instruction of the CPU's own. Its time depends on how many bytes it hashes,
/// and on nothing they hold.
public struct SHA256: Sendable {
    /// The bytes the hash takes at a time (FIPS 180-4, 5.2.1).
    private static let blockByteCount = 64

    /// The rounds of one block (FIPS 180-4, 6.2.2).
    private static let roundCount = 64

    /// The words of one block, and of the schedule kept at once.
    private static let blockWordCount = 16

    /// The bytes of one word.
    private static let wordByteCount = 4

    /// Where the message's length in bits lies in the last block (FIPS 180-4, 5.1.1).
    private static let lengthOffset = 56

    /// The byte after the message: a one bit, then zeros (FIPS 180-4, 5.1.1).
    private static let endByte: UInt8 = 0x80

    /// The hash of nothing yet: the first 32 bits of the fractional parts of the square roots of the
    /// first 8 primes (FIPS 180-4, 5.3.3).
    private static var initialState: InlineArray<8, UInt32> {
        [
            0x6a09_e667, 0xbb67_ae85, 0x3c6e_f372, 0xa54f_f53a,
            0x510e_527f, 0x9b05_688c, 0x1f83_d9ab, 0x5be0_cd19,
        ]
    }

    /// The constant of each round: the first 32 bits of the fractional parts of the cube roots of the
    /// first 64 primes (FIPS 180-4, 4.2.2).
    private static var roundConstants: InlineArray<64, UInt32> {
        [
            0x428a_2f98, 0x7137_4491, 0xb5c0_fbcf, 0xe9b5_dba5, 0x3956_c25b, 0x59f1_11f1, 0x923f_82a4, 0xab1c_5ed5,
            0xd807_aa98, 0x1283_5b01, 0x2431_85be, 0x550c_7dc3, 0x72be_5d74, 0x80de_b1fe, 0x9bdc_06a7, 0xc19b_f174,
            0xe49b_69c1, 0xefbe_4786, 0x0fc1_9dc6, 0x240c_a1cc, 0x2de9_2c6f, 0x4a74_84aa, 0x5cb0_a9dc, 0x76f9_88da,
            0x983e_5152, 0xa831_c66d, 0xb003_27c8, 0xbf59_7fc7, 0xc6e0_0bf3, 0xd5a7_9147, 0x06ca_6351, 0x1429_2967,
            0x27b7_0a85, 0x2e1b_2138, 0x4d2c_6dfc, 0x5338_0d13, 0x650a_7354, 0x766a_0abb, 0x81c2_c92e, 0x9272_2c85,
            0xa2bf_e8a1, 0xa81a_664b, 0xc24b_8b70, 0xc76c_51a3, 0xd192_e819, 0xd699_0624, 0xf40e_3585, 0x106a_a070,
            0x19a4_c116, 0x1e37_6c08, 0x2748_774c, 0x34b0_bcb5, 0x391c_0cb3, 0x4ed8_aa4a, 0x5b9c_ca4f, 0x682e_6ff3,
            0x748f_82ee, 0x78a5_636f, 0x84c8_7814, 0x8cc7_0208, 0x90be_fffa, 0xa450_6ceb, 0xbef9_a3f7, 0xc671_78f2,
        ]
    }

    /// The hash of the blocks taken so far.
    private var state = Self.initialState

    /// The bytes that do not fill a block yet.
    private var pending = InlineArray<64, UInt8>(repeating: 0)

    /// How many of `pending` hold bytes.
    private var pendingByteCount = 0

    /// How many bytes were given in all.
    private var messageByteCount: UInt64 = 0

    /// The hash of nothing yet.
    public init() {}

    /// The SHA-256 of `bytes`.
    public static func digest(of bytes: Span<UInt8>) -> Digest {
        var hash = SHA256()
        hash.update(with: bytes)
        return hash.finish()
    }

    /// Takes `bytes` after those given before.
    public mutating func update(with bytes: Span<UInt8>) {
        let constants = Self.roundConstants
        var offset = 0
        messageByteCount += UInt64(bytes.count)

        // Fill the block left unfinished first.
        while pendingByteCount > 0 && offset < bytes.count {
            pending[pendingByteCount] = bytes[offset]
            pendingByteCount += 1
            offset += 1

            if pendingByteCount == Self.blockByteCount {
                state = Self.compress(pending.span, at: 0, after: state, constants.span)
                pendingByteCount = 0
            }
        }

        while bytes.count - offset >= Self.blockByteCount {
            state = Self.compress(bytes, at: offset, after: state, constants.span)
            offset += Self.blockByteCount
        }

        while offset < bytes.count {
            pending[pendingByteCount] = bytes[offset]
            pendingByteCount += 1
            offset += 1
        }
    }

    /// The hash of every byte given: ends the message as the standard says, a one bit, zeros and the
    /// message's length in bits (FIPS 180-4, 5.1.1).
    public consuming func finish() -> Digest {
        let constants = Self.roundConstants
        let messageBitCount = messageByteCount * UInt64(UInt8.bitWidth)
        pending[pendingByteCount] = Self.endByte
        clearPending(from: pendingByteCount + 1)

        // The length does not fit after the end byte: it goes into a block of its own.
        if pendingByteCount >= Self.lengthOffset {
            state = Self.compress(pending.span, at: 0, after: state, constants.span)
            clearPending(from: 0)
        }

        var lastBlock = pending.mutableSpan
        lastBlock.storeBigEndian(messageBitCount, at: Self.lengthOffset)
        state = Self.compress(pending.span, at: 0, after: state, constants.span)
        return Digest(state)
    }

    /// The hash `state` becomes with the block at `offset` in `bytes` (FIPS 180-4, 6.2.2).
    ///
    /// `constants` is a span, since the compiler copies an array to read one word of it, in every round.
    private static func compress(
        _ bytes: Span<UInt8>,
        at offset: Int,
        after state: InlineArray<8, UInt32>,
        _ constants: Span<UInt32>
    ) -> InlineArray<8, UInt32> {
        // The last 16 words of the message schedule: word `t` takes the place of word `t - 16`.
        var schedule = InlineArray<16, UInt32>(repeating: 0)
        var (a, b, c, d) = (state[0], state[1], state[2], state[3])
        var (e, f, g, h) = (state[4], state[5], state[6], state[7])

        for round in 0..<roundCount {
            let place = round % blockWordCount

            if round < blockWordCount {
                schedule[place] = bytes.bigEndian(at: offset + round * wordByteCount)
            } else {
                schedule[place] =
                    smallSigma1(schedule[(round - 2) % blockWordCount]) &+ schedule[(round - 7) % blockWordCount]
                    &+ smallSigma0(schedule[(round - 15) % blockWordCount]) &+ schedule[place]
            }

            let choice = (e & f) ^ (~e & g)
            let majority = (a & b) ^ (a & c) ^ (b & c)
            let first = h &+ bigSigma1(e) &+ choice &+ constants[round] &+ schedule[place]
            let second = bigSigma0(a) &+ majority

            (h, g, f, e) = (g, f, e, d &+ first)
            (d, c, b, a) = (c, b, a, first &+ second)
        }

        return [
            state[0] &+ a, state[1] &+ b, state[2] &+ c, state[3] &+ d,
            state[4] &+ e, state[5] &+ f, state[6] &+ g, state[7] &+ h,
        ]
    }

    /// The standard's `Σ0` (FIPS 180-4, equation 4.4).
    private static func bigSigma0(_ word: UInt32) -> UInt32 {
        rotate(word, 2) ^ rotate(word, 13) ^ rotate(word, 22)
    }

    /// The standard's `Σ1` (FIPS 180-4, equation 4.5).
    private static func bigSigma1(_ word: UInt32) -> UInt32 {
        rotate(word, 6) ^ rotate(word, 11) ^ rotate(word, 25)
    }

    /// The standard's `σ0` (FIPS 180-4, equation 4.6).
    private static func smallSigma0(_ word: UInt32) -> UInt32 {
        rotate(word, 7) ^ rotate(word, 18) ^ (word >> 3)
    }

    /// The standard's `σ1` (FIPS 180-4, equation 4.7).
    private static func smallSigma1(_ word: UInt32) -> UInt32 {
        rotate(word, 17) ^ rotate(word, 19) ^ (word >> 10)
    }

    /// `word` rotated right by `count` bits.
    private static func rotate(_ word: UInt32, _ count: UInt32) -> UInt32 {
        word >> count | word << (UInt32(UInt32.bitWidth) - count)
    }

    /// Clears the unfinished block's bytes from `start` to its end.
    private mutating func clearPending(from start: Int) {
        for index in start..<Self.blockByteCount {
            pending[index] = 0
        }
    }
}
