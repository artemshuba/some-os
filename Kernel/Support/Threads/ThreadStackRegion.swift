/// Which slots of the thread-stack region are in use, and which already have their stack mapped.
///
/// A bitmap, one bit a slot, held inline: the region's bookkeeping allocates nothing, so the code
/// that owns it can run while the heap is being changed. Slots are handed out lowest first. A slot
/// keeps its stack mapped when it is given back, and the next taker gets it as it is, so the
/// mapped slots are always `0..<mappedSlotCount`, with no gap: the lowest free slot is either one
/// of them or the next to map.
///
/// - Context: Thread, one caller at a time. ``take(_:)`` and ``release(_:)`` trap on a slot that
///   is not in the state they expect, because that is a kernel bug, not an error to handle.
public struct ThreadStackRegion: ~Copyable {
    /// The most slots the bitmap can track: 512 words of 64 bits, a 1 GiB region of 32 KiB slots.
    /// The word count is the literal in the type of ``inUse``.
    public static let maximumSlotCount = 512 * slotsPerWord

    /// The number of slots one word of the bitmap covers.
    private static let slotsPerWord = UInt64.bitWidth

    /// Where the slots lie.
    public let layout: ThreadStackLayout

    /// How many slots are in use.
    public private(set) var slotsInUse = 0

    /// How many slots have their stack mapped: slots `0..<mappedSlotCount`, whether in use or not.
    public private(set) var mappedSlotCount = 0

    /// One bit a slot, set while it is in use; bits past the region's last slot stay clear and are
    /// never looked at.
    private var inUse = InlineArray<512, UInt64>(repeating: 0)

    /// The bookkeeping of the slots of `layout`, every one free and none mapped.
    ///
    /// - Important: Traps when the layout holds more slots than ``maximumSlotCount``.
    public init(layout: ThreadStackLayout) {
        precondition(layout.slotCount <= Self.maximumSlotCount, "the region must fit the bitmap")
        self.layout = layout
    }

    /// The lowest free slot, or nil when every slot is in use.
    public func lowestFreeSlot() -> Int? {
        // Free slots lie at or below the next one to map, so the search stops at its word.
        let candidates = min(mappedSlotCount + 1, layout.slotCount)
        // Borrow the bitmap once. Indexing the inline array here copies 4 KiB per word on the guest.
        let words = inUse.span
        var word = 0

        while word * Self.slotsPerWord < candidates {
            let free = ~words[word]

            if free != 0 {
                let slot = word * Self.slotsPerWord + free.trailingZeroBitCount
                return slot < candidates ? slot : nil
            }

            word += 1
        }

        return nil
    }

    /// Whether `slot` has its stack mapped, so taking it needs no memory.
    public func isMapped(_ slot: Int) -> Bool {
        slot < mappedSlotCount
    }

    /// Marks `slot` in use. When it was not mapped, the caller has just mapped its stack.
    ///
    /// - Important: Traps unless the slot is free and either mapped or the next to map.
    public mutating func take(_ slot: Int) {
        precondition(slot >= 0 && slot <= mappedSlotCount && slot < layout.slotCount, "the slot must be mapped or next")
        precondition(!isInUse(slot), "a thread stack slot was taken twice")

        inUse[slot / Self.slotsPerWord] |= Self.mask(of: slot)
        slotsInUse += 1

        if slot == mappedSlotCount {
            mappedSlotCount += 1
        }
    }

    /// Marks `slot` free. Its stack stays mapped for the next taker.
    ///
    /// - Important: Traps unless the slot is in use.
    public mutating func release(_ slot: Int) {
        precondition(slot >= 0 && slot < mappedSlotCount, "the slot must be mapped")
        precondition(isInUse(slot), "a thread stack slot was given back twice")

        inUse[slot / Self.slotsPerWord] &= ~Self.mask(of: slot)
        slotsInUse -= 1
    }

    /// The bit of `slot` within its word.
    private static func mask(of slot: Int) -> UInt64 {
        1 << UInt64(slot % slotsPerWord)
    }

    /// Whether `slot` is in use.
    private func isInUse(_ slot: Int) -> Bool {
        inUse[slot / Self.slotsPerWord] & Self.mask(of: slot) != 0
    }
}
