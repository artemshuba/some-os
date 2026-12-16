/// What a commit changes in a collection's entries: for each name that changes, what it comes to stand
/// for.
///
/// In the order of the names and one for each, as a tree takes them: changing a name twice leaves the
/// second change alone.
public struct EntryEdits: Sendable {
    /// What becomes of one name.
    public enum Change: Equatable, Sendable {
        /// It stands for the object of this link.
        case set(StoredLink)

        /// It stands for this large value, whose object the commit writes.
        case draft(LargeDraft)

        /// It is no entry any more.
        case removed
    }

    /// One change.
    private struct Row: Sendable {
        /// The name.
        let name: StoreName

        /// What becomes of it.
        var change: Change
    }

    /// The most names that may change.
    private let limit: Int

    /// The changes, in the order of their names.
    private var rows: [Row] = []

    /// How many blocks the pieces of all large values among them take at most that were written for them.
    public var draftBlockCount: Int {
        rows.reduce(0) { total, row in
            guard case .draft(let draft) = row.change else {
                return total
            }

            return total + draft.storedBlockCount
        }
    }

    /// The names that change, each as the removal of its entry: what decides which of a tree's nodes change.
    var keys: [TreeEdit<EntryRow>] { rows.map { .remove($0.name) } }

    /// How many names come to stand for something.
    var putCount: Int { rows.count(where: { $0.change != .removed }) }

    /// The large values among what they come to stand for, in the order of their names.
    var drafts: [LargeValue] {
        rows.compactMap { row in
            guard case .draft(let draft) = row.change else {
                return nil
            }

            return draft.value
        }
    }

    /// No changes yet, and at most `limit`.
    public init(limit: Int) {
        self.limit = limit
    }

    /// The changes to the tree of the entries, where the objects of ``drafts`` are the ones of `links`.
    func treeEdits(placing links: [StoredLink]) -> [TreeEdit<EntryRow>] {
        var links = links[...]

        return rows.map { row in
            switch row.change {
            case .set(let link):
                return .put(EntryRow(name: row.name, value: link))
            case .draft:
                guard let link = links.popFirst() else {
                    preconditionFailure("a large value was not written before its entry")
                }

                return .put(EntryRow(name: row.name, value: link))
            case .removed:
                return .remove(row.name)
            }
        }
    }

    /// What becomes of `name`; nil when it stays as it is.
    public func change(of name: StoreName) -> Change? {
        let index = position(of: name)
        return has(name, at: index) ? rows[index].change : nil
    }

    /// Whether all of `names`, which differ, may change, beside the ones that do.
    public func admits(_ names: [StoreName]) -> Bool {
        rows.count + names.count(where: { !has($0, at: position(of: $0)) }) <= limit
    }

    /// Has `name` stand for the object of `link`, as a change of that kind does.
    public mutating func set(_ name: StoreName, to link: StoredLink) -> Bool {
        set(name, to: .set(link))
    }

    /// Has `name` be no entry, whether it is one or not, as a change of that kind does.
    public mutating func remove(_ name: StoreName) -> Bool {
        set(name, to: .removed)
    }

    /// Has `change` become of `name`; returns false, and changes nothing, when as many other names change as
    /// may.
    public mutating func set(_ name: StoreName, to change: Change) -> Bool {
        let index = position(of: name)

        if has(name, at: index) {
            rows[index].change = change
            return true
        }

        guard rows.count < limit else {
            return false
        }

        rows.insert(Row(name: name, change: change), at: index)
        return true
    }

    /// Whether the change at `index` is that of `name`.
    private func has(_ name: StoreName, at index: Int) -> Bool {
        index < rows.count && rows[index].name == name
    }

    /// Where the change of `name` is, or would be: after all those of lesser names.
    private func position(of name: StoreName) -> Int {
        var lower = 0
        var upper = rows.count

        while lower < upper {
            let middle = (lower + upper) / 2

            if rows[middle].name < name {
                lower = middle + 1
            } else {
                upper = middle
            }
        }

        return lower
    }
}
