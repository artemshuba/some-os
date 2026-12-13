/// Entries filed under the tick they are due, each with an identity to take it back by.
///
/// The bookkeeping of the kernel's clock for sleeping tasks, without the suspending: its caller
/// files a task's continuation and resumes the ones this list hands back. An entry leaves the list
/// once, by ``takeDue(atTick:)`` or by ``remove(_:)``, so whoever takes it out resumes it, and only
/// they.
///
/// - Context: Thread, one caller at a time. The list allocates, as arrays do.
public struct TaskSleepers<Element> {
    /// What ``file(_:untilTick:)`` hands back, for ``remove(_:)``.
    public typealias ID = UInt64

    /// One filed element.
    private struct Entry {
        /// The tick at which the entry is due.
        let tick: UInt64

        /// The entry's identity, unique for the list's life.
        let id: ID

        let element: Element
    }

    /// The entries, by tick; entries due at the same tick in the order they were filed.
    private var entries: [Entry] = []

    /// The identity the next entry gets.
    private var nextID: ID = 0

    /// How many entries are filed.
    public var count: Int { entries.count }

    /// The tick the earliest entry is due at; nil when the list is empty.
    public var nextDueTick: UInt64? { entries.first?.tick }

    /// An empty list.
    public init() {}

    /// Files `element` to be due at `tick`, after every entry due at or before it, and returns its
    /// identity.
    public mutating func file(_ element: Element, untilTick tick: UInt64) -> ID {
        let id = nextID
        nextID += 1

        let position = entries.firstIndex { $0.tick > tick } ?? entries.endIndex
        entries.insert(Entry(tick: tick, id: id, element: element), at: position)
        return id
    }

    /// Takes the entry `id` out of the list and returns its element; nil when it already left.
    public mutating func remove(_ id: ID) -> Element? {
        guard let position = entries.firstIndex(where: { $0.id == id }) else {
            return nil
        }

        return entries.remove(at: position).element
    }

    /// Takes every entry due at or before `tick` out of the list and returns their elements, earliest
    /// first.
    public mutating func takeDue(atTick tick: UInt64) -> [Element] {
        let dueCount = entries.firstIndex { $0.tick > tick } ?? entries.endIndex
        let due = entries.prefix(dueCount).map { $0.element }
        entries.removeFirst(dueCount)
        return due
    }
}
