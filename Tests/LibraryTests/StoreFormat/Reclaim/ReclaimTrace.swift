import Testing

@testable import StoreFormat

/// A store under use while room is made in it: sessions open and end, store and commit in any order, with
/// steps of a cycle between any two calls, and after each call nothing that is reached is free.
struct ReclaimTrace: ~Copyable {
    /// An open session.
    private struct Session {
        /// Whose pins are its.
        let holder: PinHolder

        /// Its collection.
        let name: StoreName

        /// The entries it reads, and what they stand for.
        var entries: StoredLink?, documents: [StoreName: SampleDocument]

        /// What it stored and has not committed.
        var stored: [(link: StoredLink, document: SampleDocument)] = []
    }

    /// The collections, of which the last keeps no older revisions.
    static let names: [StoreName] = ["letters", "notes", "alone"]

    /// The most sessions open at a time.
    private static let maximumSessionCount = 4

    /// The store's disk.
    let disk: SimulatedDisk

    /// The store.
    var engine: StoreEngine<SimulatedMedium>

    /// What every revision that was ever committed, or about to be, holds.
    private(set) var written: [StoreName: [UInt64: [StoreName: SampleDocument]]] = [:]

    /// How many cycles came to their end.
    private(set) var cycleCount = 0

    /// How many times there was no room for something.
    private(set) var refusalCount = 0

    /// What the cycles may take.
    private let limits: ReclaimLimits

    /// What chooses what happens next.
    private var random: SeededGenerator

    /// The open sessions.
    private var sessions: [Session] = []

    /// How many documents were made.
    private var documentCount = 0

    /// An empty store of `blockCount` blocks, what happens in which `seed` decides.
    init(blockCount: Int, seed: UInt64, limits: ReclaimLimits) async throws {
        try await self.init(on: SimulatedDisk.marked(blockCount: blockCount), seed: seed, limits: limits)
    }

    /// The store on `disk`, none of whose collections is in ``names``, what happens in which `seed` decides.
    init(on disk: SimulatedDisk, seed: UInt64, limits: ReclaimLimits) async throws {
        self.disk = disk
        engine = try await disk.openEngine()
        random = SeededGenerator(seed: seed)
        self.limits = limits
    }

    /// Has one thing happen, and checks that nothing reached is free.
    mutating func goOn() async throws {
        let moment: String

        do throws(StoreFailure) {
            moment = try await doSomething()
        } catch .full {
            moment = "a refusal"
            refusalCount += 1
            endSession()
        }

        try await engine.checkNothingReachedIsFree(on: disk, "after \(moment)")
    }

    /// Ends every session, or with `holdsOn` none, makes room once more with nobody else there, and checks
    /// that exactly what is reached is in use and whole.
    mutating func finish(holdsOn: Bool) async throws {
        while !holdsOn && !sessions.isEmpty {
            endSession()
        }

        engine.stopReclaiming()
        try await engine.reclaimAll(limits)
        try await engine.checkNothingElseIsTaken(on: disk, "at the end")
        try await engine.checkEverythingReachedIsWhole()
        try await checkSessions()
    }

    /// Checks that every open session reads what it did at first.
    func checkSessions() async throws {
        for session in sessions {
            #expect(try await engine.documents(in: session.entries) == session.documents)

            for (link, document) in session.stored {
                #expect(try await engine.document(of: link) == document)
            }
        }
    }

    // MARK: - What happens

    /// Does one thing, and returns what.
    private mutating func doSomething() async throws(StoreFailure) -> String {
        switch Int.random(in: 0..<20, using: &random) {
        case 0, 1:
            try await openSession()
            return "a session opened"
        case 2, 3, 4, 5:
            try await store()
            return "an object was stored"
        case 6, 7:
            try await commit()
            return "a commit"
        case 8:
            try await commit()
            endSession()
            return "a commit whose session ended"
        case 9:
            endSession()
            return "a session ended"
        case 10:
            try await goBack()
            return "a session went back"
        case 11:
            _ = try await engine.put(document())
            return "an object was stored for nobody"
        case 12:
            try await engine.checkpoint()
            return "the same was published"
        default:
            try await reclaim()
            return "a step of the cycle"
        }
    }

    /// Opens a session on the newest revision of a collection, or on an older one.
    private mutating func openSession() async throws(StoreFailure) {
        if sessions.count == Self.maximumSessionCount {
            endSession()
        }

        let name = Self.names[Int.random(in: 0..<Self.names.count, using: &random)]
        var session = Session(holder: engine.makePinHolder(), name: name, entries: nil, documents: [:])

        if let (revision, entries) = try await anyRevision(of: name) {
            session.entries = entries
            session.documents = written[name]?[revision] ?? [:]
        }

        if let entries = session.entries {
            engine.pin(entries, for: session.holder)
        }

        sessions.append(session)
    }

    /// Any revision of `name` there still is, the newest half of the time; nil when there is none.
    private mutating func anyRevision(
        of name: StoreName
    ) async throws(StoreFailure) -> (revision: UInt64, entries: StoredLink?)? {
        guard let head = try await engine.head(of: name) else {
            return nil
        }

        let wanted = UInt64.random(in: 1...head.revision, using: &random)

        guard Bool.random(using: &random), let older = try await engine.revision(before: wanted, of: name),
            let row = try await engine.revision(older, of: name)
        else {
            return (head.revision, head.entries)
        }

        return (older, row.entries)
    }

    /// Stores a document for a session, which may go on from one the session knows.
    private mutating func store() async throws(StoreFailure) {
        guard let index = anySession() else {
            return try await openSession()
        }

        var next = document()
        var known: [StoredLink] = []

        for (link, _) in sessions[index].stored where Bool.random(using: &random) {
            known = [link]
        }

        if known.isEmpty, let name = sessions[index].documents.keys.sorted().first, Bool.random(using: &random),
            let link = try await engine.value(of: name, in: sessions[index].entries)
        {
            known = [link]
        }

        next.origin = known.first.map { ObjectID($0.digest) }
        let link = try await engine.put(next, knowing: known)
        engine.pin(link, for: sessions[index].holder)
        sessions[index].stored.append((link, next))
    }

    /// Commits what a session stored onto the entries it has, which may be an older revision's.
    private mutating func commit() async throws(StoreFailure) {
        guard let index = anySession() else {
            return try await openSession()
        }

        let session = sessions[index]
        var documents = session.documents
        var edits: [StoreName: TreeEdit<EntryRow>] = [:]

        for (link, document) in session.stored {
            let name = StoreName(stringLiteral: "entry \(Int.random(in: 0..<5, using: &random))")
            edits[name] = .put(EntryRow(name: name, value: link))
            documents[name] = document
        }

        if let name = documents.keys.sorted().last, edits[name] == nil, Bool.random(using: &random) {
            edits[name] = .remove(name)
            documents[name] = nil
        }

        let revision = (try await engine.head(of: session.name)?.revision ?? 0) + 1
        written[session.name, default: [:]][revision] = documents
        let committed = try await engine.commit(
            edits.values.sorted { $0.key < $1.key }, onto: session.entries, of: session.name,
            keepsHistory: session.name != Self.names.last)
        disk.noteAnsweredCommit()

        if let entries = committed.entries {
            engine.pin(entries, for: session.holder)
        }

        sessions[index].entries = committed.entries
        sessions[index].documents = documents
        sessions[index].stored = []
    }

    /// Has a session read another revision from now on.
    private mutating func goBack() async throws(StoreFailure) {
        guard let index = anySession(), let found = try await anyRevision(of: sessions[index].name) else {
            return
        }

        if let entries = found.entries {
            engine.pin(entries, for: sessions[index].holder)
        }

        sessions[index].entries = found.entries
        sessions[index].documents = written[sessions[index].name]?[found.revision] ?? [:]
    }

    /// Takes the cycle on by a few steps, or begins one.
    private mutating func reclaim() async throws(StoreFailure) {
        engine.startReclaiming(limits)

        for _ in 0..<Int.random(in: 1...6, using: &random) {
            if try await engine.reclaim() != nil {
                cycleCount += 1
                return
            }
        }
    }

    /// Ends any session.
    private mutating func endSession() {
        if let index = anySession() {
            engine.release(sessions.remove(at: index).holder)
        }
    }

    /// Any session; nil when none is open.
    private mutating func anySession() -> Int? {
        sessions.indices.randomElement(using: &random)
    }

    /// Another document, of one block to three.
    private mutating func document() -> SampleDocument {
        documentCount += 1
        let byteCount = Int.random(in: 0..<3, using: &random) * 4_000
        return SampleDocument(
            title: "document \(documentCount)", body: [UInt8](repeating: UInt8(documentCount % 251), count: byteCount))
    }
}
