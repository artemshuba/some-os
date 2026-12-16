/// A buffer as a virtio request carries it: its slot, where its bytes start and how many. The
/// kernel's answer carries the same for each buffer a device returned.
package struct ChainEntry: Sendable {
    /// The buffer's slot.
    package let slot: SlotName

    /// Where its bytes start.
    package let base: UInt

    /// How many bytes it has.
    package let byteCount: Int

    /// The buffer of `slot`, `byteCount` bytes at `base`.
    package init(slot: SlotName, base: UInt, byteCount: Int) {
        self.slot = slot
        self.base = base
        self.byteCount = byteCount
    }
}
