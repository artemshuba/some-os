/// The name of one of the kernel's slots, as a capability holds it: the slot's index and its
/// generation when the capability was made.
///
/// The kernel's slot table checks a name before it acts on one: an old name, of a slot since closed,
/// finds nothing. The kernel converts it to its own slot identifier; this module, which a domain
/// imports, cannot name the kernel's types.
///
/// Usable from inline, so that a frozen capability (``PageBuffer``) can hold one.
@usableFromInline
package struct SlotName: Hashable, Sendable, BitwiseCopyable {
    /// Where the slot is in the kernel's table.
    package let index: UInt32

    /// The slot's generation when the name was given out.
    package let generation: UInt32

    package init(index: UInt32, generation: UInt32) {
        self.index = index
        self.generation = generation
    }
}
