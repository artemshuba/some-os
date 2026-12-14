/// The slots of every capability: for each, what it reaches, who holds it, and its generation.
///
/// A capability is a ``SlotID``; the table is what makes one mean something. A name is good while
/// its slot is open and still has the generation the name was given with: closing a slot moves its
/// generation on and frees its index for the next slot, so an old name finds nothing, never the new
/// slot. Every look-up names the holder asking, and a slot answers only its own holder.
///
/// Each slot is also charged to someone: the holder that minted it, until it closes, wherever it
/// moves. What a slot reaches costs memory while it is open, so a quota on what a holder is charged
/// for bounds what it can make the table keep, even when it hands its slots on.
///
/// - Context: Thread, one caller at a time. The table allocates, as arrays do.
public struct SlotTable<Content> {
    /// One slot, open or free.
    private struct Entry {
        /// The generation names of this slot must have; moved on when the slot closes.
        var generation: UInt32

        /// Who holds the slot; meaningless while it is free.
        var holder: SlotHolder

        /// Who the open slot is charged to: who minted it. Kept when the slot moves; meaningless
        /// while it is free.
        var charge: SlotHolder

        /// What the slot reaches; nil while it is free.
        var content: Content?
    }

    /// Every slot, open or free, by index.
    private var entries: [Entry] = []

    /// The indices of the free slots, the most recently freed last.
    private var freeIndices: [UInt32] = []

    /// How many slots are open.
    public private(set) var openCount = 0

    /// A table with no slots.
    public init() {}

    /// Opens a slot that reaches `content`, held by `holder` and charged to it, and returns its name.
    public mutating func mint(_ content: Content, heldBy holder: SlotHolder) -> SlotID {
        mint(content, heldBy: holder, chargedTo: holder)
    }

    /// Opens a slot that reaches `content`, held by `holder` and charged to `charge`, and returns its
    /// name.
    public mutating func mint(_ content: Content, heldBy holder: SlotHolder, chargedTo charge: SlotHolder) -> SlotID {
        openCount += 1

        if let index = freeIndices.popLast() {
            entries[Int(index)].holder = holder
            entries[Int(index)].charge = charge
            entries[Int(index)].content = content
            return SlotID(index: index, generation: entries[Int(index)].generation)
        }

        entries.append(Entry(generation: 0, holder: holder, charge: charge, content: content))
        return SlotID(index: UInt32(entries.count - 1), generation: 0)
    }

    /// What `slot` reaches, when it is open, has the name's generation, and `holder` holds it;
    /// otherwise nil.
    public func content(of slot: SlotID, heldBy holder: SlotHolder) -> Content? {
        guard let index = openIndex(of: slot), entries[index].holder == holder else {
            return nil
        }

        return entries[index].content
    }

    /// Who holds `slot`, or nil when the name finds no open slot.
    public func holder(of slot: SlotID) -> SlotHolder? {
        openIndex(of: slot).map { entries[$0].holder }
    }

    /// How many open slots `holder` holds.
    public func count(heldBy holder: SlotHolder) -> Int {
        entries.count { $0.content != nil && $0.holder == holder }
    }

    /// How many open slots are charged to `charge`, whoever holds them now.
    public func count(chargedTo charge: SlotHolder) -> Int {
        entries.count { $0.content != nil && $0.charge == charge }
    }

    /// The names of the open slots `holder` holds, by index.
    public func slots(heldBy holder: SlotHolder) -> [SlotID] {
        entries.indices.compactMap { index in
            guard entries[index].content != nil, entries[index].holder == holder else {
                return nil
            }

            return SlotID(index: UInt32(index), generation: entries[index].generation)
        }
    }

    /// Hands `slot` from `holder` to `newHolder`; returns false, changing nothing, when `holder`
    /// does not hold it.
    @discardableResult
    public mutating func move(_ slot: SlotID, from holder: SlotHolder, to newHolder: SlotHolder) -> Bool {
        guard let index = openIndex(of: slot), entries[index].holder == holder else {
            return false
        }

        entries[index].holder = newHolder
        return true
    }

    /// Closes `slot` when `holder` holds it, and returns what it reached; returns nil, changing
    /// nothing, otherwise.
    public mutating func close(_ slot: SlotID, heldBy holder: SlotHolder) -> Content? {
        guard let index = openIndex(of: slot), entries[index].holder == holder else {
            return nil
        }

        return closeEntry(at: index)
    }

    /// Closes every slot `holder` holds but those named in `spared`, and returns what they reached, by
    /// index. A name in `spared` that is stale, or another holder's, spares nothing.
    public mutating func closeAll(heldBy holder: SlotHolder, sparing spared: [SlotID] = []) -> [Content] {
        var closed: [Content] = []

        for index in entries.indices where entries[index].content != nil && entries[index].holder == holder {
            let name = SlotID(index: UInt32(index), generation: entries[index].generation)

            if !spared.contains(name), let content = closeEntry(at: index) {
                closed.append(content)
            }
        }

        return closed
    }

    /// The index of the open slot `slot` names, or nil.
    private func openIndex(of slot: SlotID) -> Int? {
        let index = Int(slot.index)

        guard index < entries.count, entries[index].content != nil, entries[index].generation == slot.generation
        else {
            return nil
        }

        return index
    }

    /// Frees the slot at `index`, moves its generation on, and returns what it reached.
    private mutating func closeEntry(at index: Int) -> Content? {
        let content = entries[index].content
        entries[index].content = nil
        entries[index].generation &+= 1
        freeIndices.append(UInt32(index))
        openCount -= 1
        return content
    }
}
