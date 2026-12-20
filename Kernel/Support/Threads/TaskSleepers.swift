/// Entries filed under the moment they are due, each with an identity to take it back by.
///
/// The bookkeeping of the kernel's clock for sleeping tasks, without the suspending: its caller
/// files a task's continuation and resumes the ones this list hands back. A moment is a number that
/// only grows, in whatever unit the caller keeps: delivered ticks, counts of the hardware counter,
/// or a clock's nanoseconds. An entry leaves the list once, by ``takeDue(at:)``, ``remove(_:)`` or
/// ``removeAll(where:)``, so whoever takes it out resumes it, and only they.
///
/// - Context: Thread, one caller at a time. The list allocates, as arrays do.
public struct TaskSleepers<Element> {
    /// What ``file(_:until:)`` hands back, for ``remove(_:)``.
    public typealias ID = UInt64

    /// One filed element.
    private struct Entry {
        /// The moment at which the entry is due.
        let due: UInt64

        /// The entry's identity, unique for the list's life.
        let id: ID

        let element: Element
    }

    /// The entries, by moment; entries due at the same moment in the order they were filed.
    private var entries: [Entry] = []

    /// The identity the next entry gets.
    private var nextID: ID = 0

    /// How many entries are filed.
    public var count: Int { entries.count }

    /// The moment the earliest entry is due at; nil when the list is empty.
    public var nextDue: UInt64? { entries.first?.due }

    /// An empty list.
    public init() {}

    /// Files `element` to be due at `moment`, after every entry due at or before it, and returns its
    /// identity.
    @discardableResult
    public mutating func file(_ element: Element, until moment: UInt64) -> ID {
        let id = nextID
        nextID += 1

        let position = entries.firstIndex { $0.due > moment } ?? entries.endIndex
        entries.insert(Entry(due: moment, id: id, element: element), at: position)
        return id
    }

    /// Takes the entry `id` out of the list and returns its element; nil when it already left.
    public mutating func remove(_ id: ID) -> Element? {
        guard let position = entries.firstIndex(where: { $0.id == id }) else {
            return nil
        }

        return entries.remove(at: position).element
    }

    /// Takes every entry whose element `isLeaving` names out of the list and returns their elements,
    /// earliest first.
    @discardableResult
    public mutating func removeAll(where isLeaving: (Element) -> Bool) -> [Element] {
        var leaving: [Element] = []

        entries.removeAll { entry in
            guard isLeaving(entry.element) else { return false }
            leaving.append(entry.element)
            return true
        }

        return leaving
    }

    /// Takes every entry due at or before `moment` out of the list and returns their elements,
    /// earliest first.
    public mutating func takeDue(at moment: UInt64) -> [Element] {
        let dueCount = entries.firstIndex { $0.due > moment } ?? entries.endIndex
        let due = entries.prefix(dueCount).map { $0.element }
        entries.removeFirst(dueCount)
        return due
    }
}
