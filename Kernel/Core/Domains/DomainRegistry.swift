import Support

/// The domains, typed and hardware, the slots of every capability, and the device lines adopted for
/// driver domains.
///
/// The allocation hooks find the arena a freed pointer lies in here, and the executor the typed
/// domain a job belongs to. Every capability's operation looks its slot up here, for the holder
/// acting, and a domain's end closes every slot it held. The scheduler finds here the lines whose
/// interrupts it delivers and the clocks whose moments it looks for.
///
/// - Context: Thread, as kernel code; nothing here may be used in any other.
enum DomainRegistry {
    /// What the registry holds.
    private struct State {
        /// The typed domains whose arenas exist.
        var live: [TypedDomain] = []

        /// The slots of every capability.
        var slots = SlotTable<SlotContent>()

        /// The number the next domain is given as a holder of slots.
        var nextHolderNumber: UInt32 = 1

        /// The id the next channel wait is given.
        var nextWaitID: UInt64 = 1

        /// How many jobs typed domains have run, all of them together.
        var jobsRun = 0

        /// The device lines adopted for driver domains, in the order they were.
        var lines: [DeviceLine] = []

        /// The clocks that have waits to end, in the order their first wait came.
        var clocksWaitedOn: [DomainClock] = []
    }

    /// The most open slots a domain may be charged for, those it minted wherever they are now: what
    /// its capabilities cost the kernel is bounded, even when it hands them on in messages.
    ///
    /// Every channel hangs from an open slot of one of its ends, and a message's type is finite, so
    /// no channel keeps itself alive: a domain keeps at most this many channels in the kernel, each
    /// with at most `someOS.maximumChannelCapacity` messages.
    static let maximumSlotsPerHolder = 64

    /// The registry's state.
    ///
    /// The fourth variable the compiler cannot see is safe, exempted by hand. Its discipline:
    ///
    /// - only thread context touches it, through this type's functions, each a single access that
    ///   calls out to nothing that comes back here;
    /// - each access holds the kernel lock and ends before any switch or release of the lock;
    /// - it is changed only by kernel code, so its arrays' storage is the kernel heap's, never an
    ///   arena's.
    ///
    /// Each use says which part makes it valid.
    nonisolated(unsafe) private static var state = State()

    /// How many jobs typed domains have run, all of them together.
    static var jobsRun: Int {
        // Valid by the discipline on `state`: a read in thread context.
        unsafe state.jobsRun
    }

    /// How many slots are open, of every holder.
    static var openSlotCount: Int {
        // Valid by the discipline on `state`: a read in thread context.
        unsafe state.slots.openCount
    }

    // MARK: - Domains

    /// A holder number for a new domain, never given before.
    static func newHolder() -> SlotHolder {
        // Valid by the discipline on `state`: thread context, in kernel code.
        defer { unsafe state.nextHolderNumber += 1 }
        return unsafe .domain(state.nextHolderNumber)
    }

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

    /// The typed domain whose arena holds `address`, or nil.
    static func owner(ofAddress address: UInt) -> TypedDomain? {
        // Valid by the discipline on `state`: a read in thread context.
        for domain in unsafe state.live where domain.arena?.addresses.contains(address) == true {
            return domain
        }

        return nil
    }

    // MARK: - Slots

    /// Counts a job a typed domain runs.
    static func countJob() {
        // Valid by the discipline on `state`: thread context, in kernel code.
        unsafe state.jobsRun += 1
    }

    /// The slots `holder` holds.
    static func slots(heldBy holder: SlotHolder) -> [SlotID] {
        // Valid by the discipline on `state`: a read in thread context.
        unsafe state.slots.slots(heldBy: holder)
    }

    /// Opens a slot reaching `content`, held by `holder` and charged to it, for a domain's own
    /// operation; returns nil when the domain is already charged for ``maximumSlotsPerHolder``.
    static func mint(_ content: SlotContent, heldBy holder: SlotHolder) -> SlotID? {
        // Valid by the discipline on `state`: a read in thread context.
        let charged = unsafe state.slots.count(chargedTo: holder)

        guard holder == .kernel || charged < maximumSlotsPerHolder else {
            return nil
        }

        return open(content, heldBy: holder, chargedTo: holder)
    }

    /// Opens a slot reaching `content`, held by `holder` and charged to the kernel, whatever it
    /// holds: the kernel gives a domain what it starts with.
    static func mintForGrant(_ content: SlotContent, heldBy holder: SlotHolder) -> SlotID {
        open(content, heldBy: holder, chargedTo: .kernel)
    }

    /// What `slot` reaches, when `holder` holds it.
    static func content(of slot: SlotID, heldBy holder: SlotHolder) -> SlotContent? {
        // Valid by the discipline on `state`: a read in thread context.
        unsafe state.slots.content(of: slot, heldBy: holder)
    }

    /// What `slot` reaches, whoever holds it: for a cancellation, which the kernel or the domain may
    /// ask for, and which only takes out a waiter by its id.
    static func content(ofAnyHolder slot: SlotID) -> SlotContent? {
        // Valid by the discipline on `state`: reads in thread context.
        guard let holder = unsafe state.slots.holder(of: slot) else {
            return nil
        }

        return unsafe state.slots.content(of: slot, heldBy: holder)
    }

    /// Hands `slot` from `holder` to `newHolder`, when `holder` holds it.
    static func move(_ slot: SlotID, from holder: SlotHolder, to newHolder: SlotHolder) {
        // Valid by the discipline on `state`: thread context, in kernel code.
        unsafe state.slots.move(slot, from: holder, to: newHolder)
    }

    /// Closes `slot` when `holder` holds it, and what it reached: a console channel closes, a
    /// channel loses an end, and the slots of messages nobody will receive close too.
    static func close(_ slot: SlotID, heldBy holder: SlotHolder) {
        // Valid by the discipline on `state`: thread context, in kernel code. The access ends
        // before what the slot reached is told, which may close more slots.
        let content = unsafe state.slots.close(slot, heldBy: holder)
        content.map(closeEndpoint)
    }

    /// Ends `holder`'s part in every channel, clock and device line: forgets its waiting tasks and
    /// disables its lines, then closes every slot it held but those in `lent`, waking the other ends.
    /// Its devices are reset first, whatever their slots' places in the table: an attached buffer
    /// whose slot closes with them, or with a message that never arrives, then goes straight back,
    /// and one held elsewhere stops being attached before anything else closes.
    ///
    /// A domain's end calls it before its arena goes: after it, no kernel record points into the
    /// arena, as no waiter is left, on a lent slot either.
    static func end(_ holder: SlotHolder, sparing lent: [SlotID] = []) {
        // Valid by the discipline on `state`: reads and a change in thread context, in kernel code;
        // each access ends before the channels are told.
        for slot in unsafe state.slots.slots(heldBy: holder) {
            content(of: slot, heldBy: holder)?.holderEnded(holder)
        }

        let closed = unsafe state.slots.closeAll(heldBy: holder, sparing: lent)
        let devices = closed.filter { $0.resetsDevice }
        let others = closed.filter { !$0.resetsDevice }

        for content in devices + others {
            closeEndpoint(content)
        }
    }

    // MARK: - Device lines

    /// Adds `line`, adopted for driver domains, to those whose interrupts are delivered.
    static func adopt(_ line: DeviceLine) {
        // Valid by the discipline on `state`: thread context, in kernel code.
        unsafe state.lines.append(line)
    }

    /// Whether every adopted line is at rest: disabled, unarmed, nothing fired and nobody waiting.
    static var everyLineIsAtRest: Bool {
        // Valid by the discipline on `state`: a read in thread context.
        unsafe state.lines.allSatisfy { $0.isAtRest }
    }

    /// The adopted lines whose bits `pending` has set.
    static func lines(pendingIn pending: UInt64) -> [DeviceLine] {
        // Valid by the discipline on `state`: a read in thread context.
        unsafe state.lines.filter { $0.pendingBit & pending != 0 }
    }

    // MARK: - Clocks

    /// The clocks that have waits to end.
    static var clocksWaitedOn: [DomainClock] {
        // Valid by the discipline on `state`: a read in thread context.
        unsafe state.clocksWaitedOn
    }

    /// Adds `clock`, whose first wait has come, to those the scheduler looks at.
    static func startLooking(at clock: DomainClock) {
        // Valid by the discipline on `state`: thread context, in kernel code.
        unsafe state.clocksWaitedOn.append(clock)
    }

    /// Takes `clock`, which has no waits, from those the scheduler looks at.
    static func stopLooking(at clock: DomainClock) {
        // Valid for the same reason.
        unsafe state.clocksWaitedOn.removeAll { $0 === clock }
    }

    // MARK: - Waits

    /// A new id for a wait on a channel, an interrupt line or a clock.
    static func newWaitID() -> UInt64 {
        // Valid by the discipline on `state`: thread context, in kernel code.
        defer { unsafe state.nextWaitID += 1 }
        return unsafe state.nextWaitID
    }

    /// Opens a slot and tells what it reaches that it has one more end.
    private static func open(_ content: SlotContent, heldBy holder: SlotHolder, chargedTo charge: SlotHolder) -> SlotID
    {
        // Valid by the discipline on `state`: thread context, in kernel code. The access ends before
        // what the slot reaches is told.
        let slot = unsafe state.slots.mint(content, heldBy: holder, chargedTo: charge)
        content.endpointOpened()
        return slot
    }

    /// Tells what a closed slot reached, and closes the slots of the messages that will now never be
    /// received, which the kernel held.
    private static func closeEndpoint(_ content: SlotContent) {
        for envelope in content.endpointClosed() {
            for slot in envelope.slots {
                close(slot, heldBy: .kernel)
            }
        }
    }
}
