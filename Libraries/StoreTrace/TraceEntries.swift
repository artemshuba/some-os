/// What the names of a collection stand for, in one revision or as a transaction sees them.
public struct TraceEntries: Equatable, Sendable {
    /// How many names stand for documents: more than fit in one node of the entries' tree.
    public static let documentNameCount = 60

    /// How many names there are, the last few of them for large values.
    public static let nameCount = 63

    /// What each name stands for; nil for nothing.
    private var values = [TraceValue?](repeating: nil, count: TraceEntries.nameCount)

    /// No name stands for anything.
    init() {}

    /// What `name` stands for; nil when that is nothing.
    public internal(set) subscript(name: Int) -> TraceValue? {
        get { values[name] }
        set { values[name] = newValue }
    }

    /// The first name from `start` on, and then from the first of `names`, for which `isWanted` says yes; nil when
    /// there is none.
    func name(in names: Range<Int>, from start: Int, where isWanted: (TraceValue) -> Bool) -> Int? {
        for step in 0..<names.count {
            let name = names.lowerBound + (start + step) % names.count

            if let value = values[name], isWanted(value) {
                return name
            }
        }

        return nil
    }
}
