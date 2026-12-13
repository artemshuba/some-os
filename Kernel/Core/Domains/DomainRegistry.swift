/// The typed domains whose arenas exist, and the slots their capabilities name.
///
/// The allocation hooks find the arena a freed pointer lies in here, and the executor the domain a
/// job belongs to; a console capability's operation finds its channel.
///
/// - Context: Thread; nothing here may be used in any other.
enum DomainRegistry {
    /// One console slot: where the capability's lines go, and the domain that holds it.
    private struct Slot {
        /// Where the lines go; nil once the slot is closed.
        var channel: ConsoleChannel?

        /// Who holds the capability.
        let holder: TypedDomain
    }

    /// What the registry holds.
    private struct State {
        /// The domains whose arenas exist.
        var live: [TypedDomain] = []

        /// The console slots, by number.
        var slots: [Slot] = []
    }

    /// The registry's state.
    ///
    /// The fourth variable the compiler cannot see is safe, exempted by hand. Its discipline:
    ///
    /// - only thread context touches it, through this type's functions;
    /// - there is one CPU and kernel code is not preempted, so thread context never overlaps itself;
    /// - it is changed only by kernel code, so its arrays' storage is the kernel heap's, never an
    ///   arena's.
    ///
    /// Each use says which part makes it valid.
    nonisolated(unsafe) private static var state = State()

    /// Adds `domain`, whose arena now exists.
    static func add(_ domain: TypedDomain) {
        // Valid by the discipline on `state`: thread context, in kernel code.
        unsafe state.live.append(domain)
    }

    /// Removes `domain`, whose arena is about to end.
    static func remove(_ domain: TypedDomain) {
        // Valid for the same reason.
        unsafe state.live.removeAll { $0 === domain }
    }

    /// The domain whose arena holds `address`, or nil.
    static func owner(ofAddress address: UInt) -> TypedDomain? {
        // Valid by the discipline on `state`: a read in thread context.
        for domain in unsafe state.live where domain.arena?.addresses.contains(address) == true {
            return domain
        }

        return nil
    }

    /// A new console slot, whose lines go to `channel`, held by `holder`; returns its number.
    static func addConsoleSlot(writingTo channel: ConsoleChannel, heldBy holder: TypedDomain) -> Int {
        // Valid by the discipline on `state`: thread context, in kernel code.
        unsafe state.slots.append(Slot(channel: channel, holder: holder))
        return unsafe state.slots.count - 1
    }

    /// The channel of console slot `slot`, or nil once it is closed.
    static func channel(ofConsoleSlot slot: Int) -> ConsoleChannel? {
        // Valid by the discipline on `state`: a read in thread context.
        unsafe state.slots[slot].channel
    }

    /// Closes every slot `holder` held, so the channels' readers stop.
    static func closeSlots(heldBy holder: TypedDomain) {
        // Valid by the discipline on `state`: thread context, in kernel code.
        for index in unsafe state.slots.indices where unsafe state.slots[index].holder === holder {
            unsafe state.slots[index].channel?.close()
            unsafe state.slots[index].channel = nil
        }
    }
}
