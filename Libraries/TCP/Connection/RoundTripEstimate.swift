/// How long the peer's answers take, and how long to wait for one before sending again
/// (RFC 6298, section 2).
struct RoundTripEstimate {
    /// The timeout before anything has been measured, which is also the least there is, in nanoseconds
    /// (RFC 6298, 2.1 and 2.4).
    private static let leastTimeout: UInt64 = 1_000_000_000

    /// The most the timeout grows to, in nanoseconds (RFC 6298, 2.5).
    private static let greatestTimeout: UInt64 = 60_000_000_000

    /// The timeout when the answer to the SYN was lost, in nanoseconds (RFC 6298, 5.7).
    private static let timeoutAfterLostSynchronize: UInt64 = 3_000_000_000

    /// How finely time is measured, `G`, in nanoseconds: a thread can wake this much late.
    private static let granularity: UInt64 = 10_000_000

    /// What part of a new measurement goes into each average (RFC 6298, 2.3, `alpha` and `beta`).
    private static let smoothedDivisor: UInt64 = 8
    private static let variationDivisor: UInt64 = 4

    /// How many variations the timeout leaves above the average (RFC 6298, 2.2, `K`).
    private static let variationFactor: UInt64 = 4

    /// The factor of each wait to the one before it.
    private static let backOffFactor: UInt64 = 2

    /// The average time and its variation, `SRTT` and `RTTVAR`, or nil before the first measurement.
    private var averages: (smoothed: UInt64, variation: UInt64)?

    /// How long to wait for an answer, `RTO`, in nanoseconds.
    private(set) var timeout = RoundTripEstimate.leastTimeout

    /// The wait after one of `interval` that brought no answer.
    static func backedOff(_ interval: UInt64) -> UInt64 {
        min(interval * backOffFactor, greatestTimeout)
    }

    /// Takes a measurement. It ends any backing off.
    mutating func measure(_ nanoseconds: UInt64) {
        // Nothing longer makes a difference, and nothing then overflows.
        let sample = min(nanoseconds, Self.greatestTimeout)
        var smoothed = sample
        var variation = sample / 2

        if let averages {
            let difference = sample > averages.smoothed ? sample - averages.smoothed : averages.smoothed - sample
            variation =
                averages.variation - averages.variation / Self.variationDivisor + difference / Self.variationDivisor
            smoothed = averages.smoothed - averages.smoothed / Self.smoothedDivisor + sample / Self.smoothedDivisor
        }

        averages = (smoothed, variation)
        let wait = smoothed + max(Self.granularity, variation * Self.variationFactor)
        timeout = min(max(wait, Self.leastTimeout), Self.greatestTimeout)
    }

    /// Waits twice as long from now on, until the next measurement.
    mutating func backOff() {
        timeout = Self.backedOff(timeout)
    }

    /// Starts over for a connection whose SYN had to be sent again.
    mutating func restartAfterLostSynchronize() {
        timeout = Self.timeoutAfterLostSynchronize
    }
}
