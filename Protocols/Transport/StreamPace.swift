/// The slowest that the other end of a stream may be: how long a transfer may take in all, however steadily its
/// bytes trickle.
///
/// A limit for each step alone would let a peer that takes or sends a little now and then keep its connection, and
/// what is held for it, for as long as it likes.
public struct StreamPace: Sendable {
    private static let nanosecondsPerSecond: UInt64 = 1_000_000_000

    /// What every transfer may take, beside the time for its bytes.
    private let baseSeconds: UInt64

    /// The rate that the time for the bytes is counted at.
    private let bytesPerSecond: UInt64

    /// A pace of `baseSeconds`, and a second for each `bytesPerSecond`.
    ///
    /// - Precondition: `bytesPerSecond` is not zero.
    public init(baseSeconds: UInt64, bytesPerSecond: UInt64) {
        precondition(bytesPerSecond > 0, "a pace has a rate")

        self.baseSeconds = baseSeconds
        self.bytesPerSecond = bytesPerSecond
    }

    /// How long `byteCount` bytes may take in all; the longest time there is when that does not fit.
    public func nanoseconds(forBytes byteCount: UInt64) -> UInt64 {
        let (seconds, addingOverflows) = baseSeconds.addingReportingOverflow(byteCount / bytesPerSecond)
        let (nanoseconds, overflows) = seconds.multipliedReportingOverflow(by: Self.nanosecondsPerSecond)
        return addingOverflows || overflows ? .max : nanoseconds
    }
}
