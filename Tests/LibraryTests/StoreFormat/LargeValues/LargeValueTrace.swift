import Testing

@testable import StoreFormat

/// Large values under use while room is made in their store: transactions write, cut, rename, drop and commit
/// them with steps of a cycle between any two calls, and after each call nothing that is reached is free.
struct LargeValueTrace: ~Copyable {
    /// An open transaction.
    private struct Session {
        /// Whose pin is the one of the entries it reads, and whose are its drafts'.
        var entriesHolder: PinHolder, draftsHolder: PinHolder

        /// The entries it reads, and what they stand for.
        var entries: StoredLink?, base: [StoreName: [UInt8]]

        /// Its changes, and what its view has with them.
        var edits = EntryEdits(limit: 8), view: [StoreName: [UInt8]]
    }

    /// The collection, and its entries.
    static let files: StoreName = "files", names: [StoreName] = ["a", "b", "c"]

    /// The longest value, a little more than two pieces.
    private static let maximumByteCount = 2 * LargeValue.chunkByteCount + 5_000

    /// The store's disk.
    let disk: SimulatedDisk

    /// The store.
    var engine: StoreEngine<SimulatedMedium>

    /// How many cycles came to their end, how many commits were done, and how often there was no room.
    private(set) var cycleCount = 0, commitCount = 0, refusalCount = 0

    /// What the cycles may take.
    private let limits: ReclaimLimits

    /// What chooses what happens next.
    private var random: SeededGenerator

    /// The open transactions: they all may commit, as each takes its own entries along.
    private var sessions: [Session] = []

    /// An empty store of `blockCount` blocks, what happens in which `seed` decides.
    init(blockCount: Int, seed: UInt64, limits: ReclaimLimits) async throws {
        disk = SimulatedDisk.marked(blockCount: blockCount)
        engine = try await disk.openEngine()
        random = SeededGenerator(seed: seed)
        self.limits = limits
    }

    /// Has one thing happen, and checks that nothing reached is free.
    mutating func goOn() async throws {
        var moment = "a refusal"

        do throws(StoreFailure) {
            moment = try await doSomething()
        } catch .full {
            // A refused call leaves the transaction what it had; somebody lets go of something.
            refusalCount += 1
            try await checkSessions()
            endSession()
        }

        try await engine.checkNothingReachedIsFree(on: disk, "after \(moment)")
    }

    /// Makes room once more, and checks that exactly what is reached is in use and whole, and that every open
    /// transaction has what it wrote.
    mutating func finish() async throws {
        engine.stopReclaiming()
        try await engine.reclaimAll(limits)
        try await engine.checkNothingElseIsTaken(on: disk, "at the end")
        try await engine.checkEverythingReachedIsWhole()
        try await checkSessions()
    }

    /// Checks that every transaction sees its entries with its changes.
    func checkSessions() async throws {
        for session in sessions {
            for name in Self.names {
                let found = try await value(of: name, in: session)
                #expect(try await found.asyncMap { try await engine.bytes(of: $0) } == session.view[name])
            }
        }
    }

    // MARK: - What happens

    /// Does one thing, and returns what.
    private mutating func doSomething() async throws(StoreFailure) -> String {
        guard let index = sessions.indices.randomElement(using: &random) else {
            try await openSession()
            return "a session opened"
        }

        switch Int.random(in: 0..<20, using: &random) {
        case 0, 1:
            try await openSession()
            return "a session opened"
        case 2, 3, 4, 5, 6:
            try await write(in: index)
            return "a write"
        case 7:
            try await truncate(in: index)
            return "a truncation"
        case 8:
            rename(in: index)
            return "a renaming"
        case 9:
            let name = anyName()
            change(name, to: .removed, nil, in: index)
            return "a removal"
        case 10, 11, 12:
            try await commit(index)
            return "a commit"
        case 13:
            endSession()
            return "a session ended"
        default:
            try await reclaim()
            return "a step of the cycle"
        }
    }

    /// Opens a transaction on any revision.
    private mutating func openSession() async throws(StoreFailure) {
        if sessions.count == 3 {
            endSession()
        }

        let newest = try await engine.head(of: Self.files)?.revision ?? 0
        let before = UInt64.random(in: 1...newest + 1, using: &random)
        let revision = try await engine.revision(before: before, of: Self.files) ?? newest
        let entries = try await engine.revision(revision, of: Self.files)?.entries
        var session = Session(
            entriesHolder: engine.makePinHolder(), draftsHolder: engine.makePinHolder(), entries: entries, base: [:],
            view: [:])

        for name in Self.names {
            if let value = try await engine.largeValue(of: name, in: entries) {
                session.base[name] = try await engine.bytes(of: value)
            }
        }

        session.view = session.base
        entries.map { engine.pin($0, for: session.entriesHolder) }
        sessions.append(session)
    }

    /// Puts a run of bytes into a value, or makes one.
    private mutating func write(in index: Int) async throws(StoreFailure) {
        let name = anyName()
        var bytes = sessions[index].view[name] ?? []
        let offset = Int.random(in: 0...bytes.count, using: &random)
        let longest = min(Self.maximumByteCount - offset, LargeValue.maximumTransferByteCount)
        let new = sampleBytes(.random(in: 0...longest, using: &random), seed: random.next())
        let draft = try await engine.write(
            StoreEngine.buffer(holding: new[...]), count: new.count, at: UInt64(offset),
            to: try await draft(of: name, in: sessions[index]))
        bytes.replaceSubrange(offset..<min(bytes.count, offset + new.count), with: new)
        change(name, to: .draft(draft), bytes, in: index)
    }

    /// Cuts a value off.
    private mutating func truncate(in index: Int) async throws(StoreFailure) {
        let name = anyName()

        guard let bytes = sessions[index].view[name] else {
            return
        }

        let count = Int.random(in: 0...bytes.count, using: &random)
        let draft = try await engine.truncate(try await draft(of: name, in: sessions[index]), to: UInt64(count))
        change(name, to: .draft(draft), Array(bytes.prefix(count)), in: index)
    }

    /// Has another name stand for what one stands for.
    private mutating func rename(in index: Int) {
        let name = anyName()
        let other = anyName()

        guard name != other, let change = sessions[index].edits.change(of: name), change != .removed else {
            return
        }

        let bytes = sessions[index].view[name]
        let replaced = sessions[index].edits.change(of: other)
        #expect(sessions[index].edits.set(other, to: change) == true && sessions[index].edits.remove(name) == true)
        sessions[index].view[other] = bytes
        sessions[index].view[name] = nil
        engine.replacePin(of: Self.value(in: replaced), with: nil, for: sessions[index].draftsHolder)
    }

    /// Commits a transaction, which then starts another from what it committed.
    private mutating func commit(_ index: Int) async throws(StoreFailure) {
        let session = sessions[index]
        let entries = try await engine.commit(session.edits, onto: session.entries, of: Self.files).entries
        disk.noteAnsweredCommit()
        commitCount += 1
        let holders = (engine.makePinHolder(), engine.makePinHolder())
        entries.map { engine.pin($0, for: holders.0) }
        engine.release(session.entriesHolder)
        engine.release(session.draftsHolder)
        sessions[index] = Session(
            entriesHolder: holders.0, draftsHolder: holders.1, entries: entries, base: session.view,
            view: session.view)
    }

    /// Takes the cycle on by a few steps, or begins one.
    private mutating func reclaim() async throws(StoreFailure) {
        engine.startReclaiming(limits)

        for _ in 0..<Int.random(in: 1...20, using: &random) {
            if try await engine.reclaim() != nil {
                cycleCount += 1
                return
            }
        }
    }

    /// Ends any session.
    private mutating func endSession() {
        if let index = sessions.indices.randomElement(using: &random) {
            let session = sessions.remove(at: index)
            engine.release(session.entriesHolder)
            engine.release(session.draftsHolder)
        }
    }

    // MARK: - Names and values

    /// Has `change` become of `name`, which then has `bytes`.
    private mutating func change(_ name: StoreName, to change: EntryEdits.Change, _ bytes: [UInt8]?, in index: Int) {
        let old = Self.value(in: sessions[index].edits.change(of: name))
        #expect(sessions[index].edits.set(name, to: change) == true)
        sessions[index].view[name] = bytes
        engine.replacePin(of: old, with: Self.value(in: change), for: sessions[index].draftsHolder)
    }

    /// Any of the entries' names.
    private mutating func anyName() -> StoreName {
        Self.names[Int.random(in: 0..<Self.names.count, using: &random)]
    }

    /// The large value that `change` has a name stand for; nil when it is another change.
    private static func value(in change: EntryEdits.Change?) -> LargeValue? {
        guard case .draft(let draft) = change else {
            return nil
        }

        return draft.value
    }

    /// The value of `name` as `session` sees it.
    private func value(of name: StoreName, in session: Session) async throws(StoreFailure) -> LargeValue? {
        switch session.edits.change(of: name) {
        case .draft(let draft): return draft.value
        case .set(let link): return try await engine.largeValue(of: link)
        case .removed: return nil
        case nil: return try await engine.largeValue(of: name, in: session.entries)
        }
    }

    /// The draft of `name` in `session`, made from the value it has when there is none yet.
    private func draft(of name: StoreName, in session: Session) async throws(StoreFailure) -> LargeDraft {
        if case .draft(let draft) = session.edits.change(of: name) {
            return draft
        }

        return LargeDraft(of: try await value(of: name, in: session) ?? .empty)
    }
}

extension Optional {
    /// What `transform` makes of the value; nil when there is none.
    fileprivate func asyncMap<Result>(_ transform: (Wrapped) async throws -> Result) async rethrows -> Result? {
        guard let value = self else {
            return nil
        }

        return try await transform(value)
    }
}
