/// Lists of numbered slots that share their memory, since each slot is in one list at most.
///
/// A slot leaves from anywhere in its list at once, so neither the lists nor their lengths matter.
struct SlotLinks {
    /// The two ends of one list. It names its slots, and the links between them are elsewhere.
    struct List {
        /// The slot that has been in the list longest, or ``SlotLinks/none``.
        fileprivate(set) var first = SlotLinks.none

        /// The slot that came last, or ``SlotLinks/none``.
        fileprivate(set) var last = SlotLinks.none
    }

    /// What stands for a slot where there is none.
    fileprivate static let none: Int32 = -1

    /// The slot behind each one in its list.
    private var following: [Int32]

    /// The slot before each one in its list.
    private var preceding: [Int32]

    /// No slot in any list, for slots below `slotCount`.
    init(slotCount: Int) {
        following = [Int32](repeating: Self.none, count: slotCount)
        preceding = [Int32](repeating: Self.none, count: slotCount)
    }

    /// Puts `slot` last in `list`.
    ///
    /// - Precondition: it is in no list.
    mutating func append(_ slot: Int, to list: inout List) {
        following[slot] = Self.none
        preceding[slot] = list.last

        if list.last == Self.none {
            list.first = Int32(slot)
        } else {
            following[Int(list.last)] = Int32(slot)
        }

        list.last = Int32(slot)
    }

    /// Takes `slot` out of `list`.
    ///
    /// - Precondition: it is in that list.
    mutating func remove(_ slot: Int, from list: inout List) {
        let next = following[slot]
        let previous = preceding[slot]

        if previous == Self.none {
            list.first = next
        } else {
            following[Int(previous)] = next
        }

        if next == Self.none {
            list.last = previous
        } else {
            preceding[Int(next)] = previous
        }
    }

    /// Takes the first slot out of `list`, or returns nil when that is empty.
    mutating func removeFirst(from list: inout List) -> Int? {
        guard list.first != Self.none else {
            return nil
        }

        let slot = Int(list.first)
        remove(slot, from: &list)

        return slot
    }
}
