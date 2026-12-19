/// The deadlines of numbered slots, the earliest at hand: a binary heap that knows where each slot is.
///
/// Setting one costs a logarithm of how many there are, so the number of connections hardly matters.
struct DeadlineQueue {
    /// A slot and its deadline.
    struct Entry {
        let deadline: TransportInstant
        let slot: Int32
    }

    /// What stands for the place of a slot without a deadline.
    private static let none: Int32 = -1

    /// The heap: no entry is earlier than the one at half its index.
    private var entries: [Entry] = []

    /// Where in the heap each slot is.
    private var places: [Int32]

    /// The entry with the earliest deadline, or nil when no slot has one.
    var first: Entry? { entries.first }

    /// No deadline, for slots below `slotCount`.
    init(slotCount: Int) {
        places = [Int32](repeating: Self.none, count: slotCount)
        entries.reserveCapacity(slotCount)
    }

    /// Gives `slot` this deadline in place of the one it has, or none.
    mutating func set(_ deadline: TransportInstant?, for slot: Int) {
        let place = Int(places[slot])

        guard let deadline else {
            if place >= 0 {
                remove(at: place)
            }

            return
        }

        let entry = Entry(deadline: deadline, slot: Int32(slot))

        if place >= 0 {
            entries[place] = entry
            settle(place)
        } else {
            entries.append(entry)
            places[slot] = Int32(entries.count - 1)
            settle(entries.count - 1)
        }
    }

    /// Takes the entry at `place` out, and puts the last one there.
    private mutating func remove(at place: Int) {
        places[Int(entries[place].slot)] = Self.none
        let last = entries.removeLast()

        if place < entries.count {
            entries[place] = last
            places[Int(last.slot)] = Int32(place)
            settle(place)
        }
    }

    /// Moves the entry at `start` to where it belongs.
    private mutating func settle(_ start: Int) {
        var place = start

        while place > 0, entries[place].deadline < entries[(place - 1) / 2].deadline {
            exchange(place, (place - 1) / 2)
            place = (place - 1) / 2
        }

        while true {
            var earliest = place

            for child in 2 * place + 1..<2 * place + 3 where child < entries.count {
                if entries[child].deadline < entries[earliest].deadline {
                    earliest = child
                }
            }

            guard earliest != place else {
                return
            }

            exchange(place, earliest)
            place = earliest
        }
    }

    private mutating func exchange(_ first: Int, _ second: Int) {
        entries.swapAt(first, second)
        places[Int(entries[first].slot)] = Int32(first)
        places[Int(entries[second].slot)] = Int32(second)
    }
}
