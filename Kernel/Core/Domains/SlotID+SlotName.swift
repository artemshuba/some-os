import Support
import SwiftOS

// A capability's slot name and the slot table's identifier are the same two numbers: SwiftOS names
// slots its own way, since a domain may not see the kernel's types.

extension SlotID {
    /// The identifier `name` gives.
    init(_ name: SlotName) {
        self.init(index: name.index, generation: name.generation)
    }
}

extension SlotName {
    /// The name a capability holds for `slot`.
    init(_ slot: SlotID) {
        self.init(index: slot.index, generation: slot.generation)
    }
}
