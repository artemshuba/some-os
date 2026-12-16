/// Why taking pages from an allowance failed. Nothing was taken then.
public enum PageError: Error, Equatable, Sendable {
    /// A buffer holds at least one page.
    case invalidPageCount

    /// The allowance has fewer pages left than asked for: its buffers, wherever they went, hold the
    /// rest until they are dropped.
    case allowanceExhausted

    /// The machine has no run of free page frames that long.
    case outOfFrames

    /// The domain has made as many capabilities as it may: those it holds, and those it sent away
    /// that have not closed yet.
    case outOfSlots

    /// The domain no longer holds the allowance.
    case closed
}
