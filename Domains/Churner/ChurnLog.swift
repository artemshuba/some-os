/// What the churner remembers across the lives of the storage domain: every commit it was told of, to require
/// that none is lost and none is done twice.
actor ChurnLog {
    /// The last revision of each collection that the churner was told of; nil before it looked.
    private var revisions: [UInt64?]

    /// Whether every revision was the one that had to come.
    private(set) var isRight = true

    /// How often a task waited for room.
    private(set) var waitCount = 0

    /// The log of `collectionCount` collections.
    init(collectionCount: Int) {
        revisions = [UInt64?](repeating: nil, count: collectionCount)
    }

    /// Notes that a life of the storage domain shows the collection `index` at `revision`: the last one the
    /// churner was told of, or the one after it, whose commit that life's forerunner did not answer.
    func begin(_ index: Int, at revision: UInt64) {
        if let last = revisions[index], revision != last && revision != last + 1 {
            isRight = false
        }

        revisions[index] = revision
    }

    /// Notes that the collection `index` came to `revision`, the one after the last.
    func note(_ revision: UInt64, of index: Int) {
        if let last = revisions[index], revision != last + 1 {
            isRight = false
        }

        revisions[index] = revision
    }

    /// Notes that a task waits for room.
    func noteWait() {
        waitCount += 1
    }
}
