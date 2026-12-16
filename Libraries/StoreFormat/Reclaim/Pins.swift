/// What the open sessions still lead to, whatever became of it in the store since: the entries they read
/// and the objects they stored that no revision has yet.
///
/// A session pins what it is given before the engine goes to anybody else. What it can reach from there
/// needs no pin of its own.
struct Pins: Sendable {
    /// Where a walk over all pins is.
    struct Position: Sendable {
        /// The holder whose pins are next, or the first one after it that is still there.
        fileprivate var number: UInt64 = 0

        /// Which of its pins is next.
        fileprivate var index = 0

        /// Whether the object that one had when the walk began was given, and the one it has is next.
        fileprivate var isPastEarlier = false
    }

    /// The place of one object that is kept. It stays when the object is let go alone, which keeps the places
    /// of the others for a walk that is on its way through them.
    private struct Pin {
        /// The object; nil when it was let go.
        var link: StoredLink?

        /// The object that was here when a walk began, and is not any more.
        var earlier: StoredLink?

        /// Whether a walk began with ``link`` here.
        var isOlderThanWalk = false
    }

    /// One session's.
    private struct Held {
        /// Whose they are.
        let holder: PinHolder

        /// The objects.
        var pins: [Pin] = []

        /// Whether the session ended, and they stay for a walk that has not come to them.
        var isReleased = false
    }

    /// All of them, in the order of their holders' numbers.
    private var held: [Held] = []

    /// The number of the next holder.
    private var nextNumber: UInt64 = 0

    /// Whether what is let go stays, for a walk that began with it.
    private var keepsReleased = false

    /// A holder of no pins yet.
    mutating func makeHolder() -> PinHolder {
        let holder = PinHolder(number: nextNumber)
        nextNumber += 1
        held.append(Held(holder: holder))
        return holder
    }

    /// Adds the object of `link` to those of `holder`.
    ///
    /// - Precondition: `holder` was not let go.
    mutating func pin(_ link: StoredLink, for holder: PinHolder) {
        let index = index(of: holder)

        if !held[index].pins.contains(where: { $0.link == link }) {
            place(link, in: index)
        }
    }

    /// Has `new` take the place of `old` among those of `holder`; nil of either stands for none.
    ///
    /// A walk that began with `old` still comes to it: `new` was written since, and marked then, so the walk
    /// does not look under it for what both lead to. What came and went during the walk stays for nobody,
    /// so however often a session replaces one pin, it keeps two objects at most.
    ///
    /// - Precondition: `holder` was not let go.
    mutating func replace(_ old: StoredLink?, with new: StoredLink?, for holder: PinHolder) {
        let index = index(of: holder)

        guard let old, let slot = held[index].pins.firstIndex(where: { $0.link == old }) else {
            if let new {
                place(new, in: index)
            }

            return
        }

        if held[index].pins[slot].isOlderThanWalk {
            held[index].pins[slot].earlier = old
            held[index].pins[slot].isOlderThanWalk = false
        }

        held[index].pins[slot].link = new
    }

    /// Lets go of everything `holder` has.
    mutating func release(_ holder: PinHolder) {
        guard let index = held.firstIndex(where: { $0.holder == holder }) else {
            return
        }

        if keepsReleased {
            held[index].isReleased = true
        } else {
            held.remove(at: index)
        }
    }

    /// Where the pins of `holder` are, who has not let go.
    private func index(of holder: PinHolder) -> Int {
        guard let index = held.firstIndex(where: { $0.holder == holder && !$0.isReleased }) else {
            preconditionFailure("a session that ended pins an object")
        }

        return index
    }

    /// Adds `link` to the pins at `index`, where one was let go if there is such a place.
    private mutating func place(_ link: StoredLink, in index: Int) {
        if let slot = held[index].pins.firstIndex(where: { $0.link == nil }) {
            held[index].pins[slot].link = link
        } else {
            held[index].pins.append(Pin(link: link))
        }
    }

    // MARK: - For a walk

    /// Has everything stay that is pinned now, for a walk to come to, until ``endKeeping()``.
    ///
    /// A session may make an object reachable that only it had, and end, before the walk comes to its
    /// pins. Nothing else would lead the walk to what that object links to.
    mutating func keepReleased() {
        keepsReleased = true

        for index in held.indices {
            for slot in held[index].pins.indices {
                held[index].pins[slot].isOlderThanWalk = held[index].pins[slot].link != nil
            }
        }
    }

    /// Lets go of what stayed for the walk alone.
    mutating func endKeeping() {
        keepsReleased = false
        held.removeAll { $0.isReleased }

        for index in held.indices {
            for slot in held[index].pins.indices {
                held[index].pins[slot].earlier = nil
                held[index].pins[slot].isOlderThanWalk = false
            }
        }
    }

    /// The pin at `position`, which goes on to the next; nil after the last.
    func next(after position: inout Position) -> StoredLink? {
        while let next = held.first(where: { $0.holder.number >= position.number }) {
            if next.holder.number > position.number {
                position = Position(number: next.holder.number)
            }

            while position.index < next.pins.count {
                let pin = next.pins[position.index]

                if !position.isPastEarlier, let earlier = pin.earlier {
                    position.isPastEarlier = true
                    return earlier
                }

                position.isPastEarlier = false
                position.index += 1

                if let link = pin.link {
                    return link
                }
            }

            position = Position(number: next.holder.number + 1)
        }

        return nil
    }
}
