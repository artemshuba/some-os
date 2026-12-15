/// Which of two answers came first: that a snapshot was opened, or that there is room.
actor AnswerOrder {
    /// Whether the snapshot's did.
    private(set) var wasSnapshotFirst = false

    /// Whether the other came.
    private var isRoomNoted = false

    /// Notes that the wait for room is over.
    func noteRoom() {
        isRoomNoted = true
    }

    /// Notes that the snapshot was opened.
    func noteSnapshot() {
        wasSnapshotFirst = !isRoomNoted
    }
}
