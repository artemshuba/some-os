import Support

/// What a box may use: the slots behind the handles it names in its calls.
///
/// Handle `n` names the slot of the `n`-th capability the box was given, from 1. One that was withheld
/// names nothing, and those after it keep their numbers.
struct BoxHandles {
    /// The box, as the holder of the slots.
    private let holder: SlotHolder

    /// The slot of handle `n` is element `n - 1`, nil when it names nothing.
    private let slots: [SlotID?]

    /// Gives `holder` a slot for each of `capabilities`.
    init(handing capabilities: [Capability?], to holder: SlotHolder) {
        self.holder = holder
        slots = capabilities.map { capability in
            capability.map { DomainRegistry.mintForGrant($0.slotContent, heldBy: holder) }
        }
    }

    /// What the slot of `handle` lets the box write to, or nil when the handle names no slot the box
    /// holds, or one that cannot be written.
    func output(named handle: UInt64) -> BoxOutput? {
        switch content(named: handle) {
        case .console(let channel)?: .console(channel)
        case .pipeWriter(let pipe)?: .pipe(pipe)
        default: nil
        }
    }

    /// What the slot of `handle` lets the box read, or nil when the handle names no slot the box holds, or
    /// one that cannot be read.
    func input(named handle: UInt64) -> BoxInput? {
        switch content(named: handle) {
        case .input(let input)?: .console(input)
        case .pipeReader(let pipe)?: .pipe(pipe)
        default: nil
        }
    }

    /// Tells every console channel of the box that it starts, or stops, waiting for input, so that a
    /// prompt without a line feed is shown while the answer is awaited.
    func setAwaitsAnswer(_ awaits: Bool) {
        for case .console(let channel)? in slots.map({ content(of: $0) }) {
            channel.setAwaitsAnswer(awaits)
        }
    }

    /// What the slot of `handle` holds, or nil when the handle names no slot the box holds.
    private func content(named handle: UInt64) -> SlotContent? {
        guard handle >= 1, handle <= UInt64(slots.count) else {
            return nil
        }

        return content(of: slots[Int(handle - 1)])
    }

    /// What `slot` holds, or nil when there is none, or it is the box's no longer.
    private func content(of slot: SlotID?) -> SlotContent? {
        slot.flatMap { DomainRegistry.content(of: $0, heldBy: holder) }
    }
}
