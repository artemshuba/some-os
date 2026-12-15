/// One change to a tree's rows.
enum TreeEdit<Row: TreeRow>: Sendable {
    /// The row is there afterwards, in place of any other with its key.
    case put(Row)

    /// No row with the key is there afterwards.
    case remove(Row.Key)

    /// Whether it may add a row.
    var isPut: Bool {
        if case .put = self {
            return true
        }

        return false
    }

    /// The key whose row changes.
    var key: Row.Key {
        switch self {
        case .put(let row):
            return row.key
        case .remove(let key):
            return key
        }
    }
}
