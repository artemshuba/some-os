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
    }

    /// One session's.
    private struct Held {
        /// Whose they are.
        let holder: PinHolder

        /// The objects.
        var links: [StoredLink] = []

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
        guard let index = held.firstIndex(where: { $0.holder == holder && !$0.isReleased }) else {
            preconditionFailure("a session that ended pins an object")
        }

        if !held[index].links.contains(link) {
            held[index].links.append(link)
        }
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

    // MARK: - For a walk

    /// Has everything stay that is pinned now, for a walk to come to, until ``endKeeping()``.
    ///
    /// A session may make an object reachable that only it had, and end, before the walk comes to its
    /// pins. Nothing else would lead the walk to what that object links to.
    mutating func keepReleased() {
        keepsReleased = true
    }

    /// Lets go of what stayed for the walk alone.
    mutating func endKeeping() {
        keepsReleased = false
        held.removeAll { $0.isReleased }
    }

    /// The pin at `position`, which goes on to the next; nil after the last.
    func next(after position: inout Position) -> StoredLink? {
        while let pins = held.first(where: { $0.holder.number >= position.number }) {
            if pins.holder.number > position.number {
                position = Position(number: pins.holder.number)
            }

            if position.index < pins.links.count {
                position.index += 1
                return pins.links[position.index - 1]
            }

            position = Position(number: pins.holder.number + 1)
        }

        return nil
    }
}
