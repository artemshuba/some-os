import Support
import someOS

extension DomainServices {
    /// A right to read and wait on `clock` held by `holder`, minted by the kernel as part of its
    /// grant.
    static func mintClock(over clock: DomainClock, heldBy holder: SlotHolder) -> MonotonicClock {
        let slot = TypedDomain.asKernel { DomainRegistry.mintForGrant(.clock(clock), heldBy: holder) }
        return MonotonicClock(slot: SlotName(slot))
    }

    // MARK: - KernelServices

    func readClock(_ clock: SlotName) -> UInt64? {
        let actor = TypedDomain.actingHolder

        return TypedDomain.asKernel {
            guard case .clock(let clock)? = DomainRegistry.content(of: SlotID(clock), heldBy: actor) else {
                return nil
            }

            return clock.now
        }
    }
}
