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

        /// It is no entry any more.
        case removed
    }

    /// The most names that may change.
    private let limit: Int

    /// The changes, in the order of their names.
    private(set) var rows: [TreeEdit<EntryRow>] = []

    /// No changes yet, and at most `limit`.
    public init(limit: Int) {
        self.limit = limit
    }

    /// What becomes of `name`; nil when it stays as it is.
    public func change(of name: StoreName) -> Change? {
        let index = position(of: name)

        guard index < rows.count, rows[index].key == name else {
            return nil
        }

        switch rows[index] {
        case .put(let row):
            return .set(row.value)
        case .remove:
            return .removed
        }
    }

    /// Has `name` stand for the object of `link`; returns false, and changes nothing, when as many other
    /// names change as may.
    public mutating func set(_ name: StoreName, to link: StoredLink) -> Bool {
        place(.put(EntryRow(name: name, value: link)))
    }

    /// Has `name` be no entry, whether it is one or not; returns what ``set(_:to:)`` does.
    public mutating func remove(_ name: StoreName) -> Bool {
        place(.remove(name))
    }

    /// Puts `edit` where it belongs, in place of one with its name.
    private mutating func place(_ edit: TreeEdit<EntryRow>) -> Bool {
        let index = position(of: edit.key)

        if index < rows.count, rows[index].key == edit.key {
            rows[index] = edit
            return true
        }

        guard rows.count < limit else {
            return false
        }

        rows.insert(edit, at: index)
        return true
    }

    /// Where the change of `name` is, or would be: after all those of lesser names.
    private func position(of name: StoreName) -> Int {
        var lower = 0
        var upper = rows.count

        while lower < upper {
            let middle = (lower + upper) / 2

            if rows[middle].key < name {
                lower = middle + 1
            } else {
                upper = middle
            }
        }

        return lower
    }
}
