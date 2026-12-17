/// The start of a wake measurement. A single ready thread signals the lowest-numbered idle peer.
/// A tick on another core gives no information about how soon that peer's next tick will arrive.
public enum IdleWakeProbe {
    /// The peer to observe once every other core is waiting and that peer has ticked.
    /// The mask excludes the caller and can contain gaps in the core numbers.
    public static func target(waiting: UInt8, peerCount: Int, hasTicked: (CoreIndex) -> Bool) -> CoreIndex? {
        guard waiting.nonzeroBitCount == peerCount,
            let target = CoreIndex(rawValue: waiting.trailingZeroBitCount)
        else {
            return nil
        }

        return hasTicked(target) ? target : nil
    }
}
