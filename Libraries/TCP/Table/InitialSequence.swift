/// Where the stream of a new connection begins (RFC 9293, 3.4.1; RFC 6528).
///
/// A clock keeps the numbers of two connections between the same ends apart. A secret keeps a stranger
/// from telling the numbers of one connection from those of another.
struct InitialSequence {
    /// How long the clock stays at one number, in nanoseconds (RFC 9293, 3.4.1).
    private static let tickNanoseconds: UInt64 = 4_000

    /// How far past the last number of an earlier connection a new one begins at least: past any window
    /// the earlier one had.
    private static let distance = 65_536

    let secret: HashKey
    let localAddress: UInt32

    /// The first number of the connection `key`, opened now. `last` is the one that an earlier
    /// connection between the same ends would have sent next, if it is remembered.
    func number(for key: ConnectionKey, after last: SequenceNumber?, now: TransportInstant) -> SequenceNumber {
        let clock = UInt32(truncatingIfNeeded: now.nanoseconds / Self.tickNanoseconds)
        let hash = key.hash(with: secret, localAddress: localAddress, for: .initialSequence)
        let number = SequenceNumber(rawValue: clock &+ UInt32(truncatingIfNeeded: hash))

        guard let last else {
            return number
        }

        // An earlier connection that sent faster than the clock runs is still ahead of it.
        let least = last.advanced(by: Self.distance)
        return number.offset(from: least) >= 0 ? number : least
    }
}
