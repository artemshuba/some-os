import StoreTrace

@testable import StoreFormat

/// The engine over a ``SimulatedDisk`` as what a trace runs on. It pins for each session what the storage domain
/// does, and everything that can go wrong can happen to it.
struct EngineTarget: ~Copyable, TraceTarget {
    /// What a session keeps.
    struct Hold {
        /// Its collection.
        let collection: Int

        /// The entries it reads.
        var entries: StoredLink?

        /// Who keeps those.
        var entriesHolder: PinHolder

        /// Who keeps what it stored.
        var storedHolder: PinHolder

        /// What its transaction changed.
        var edits = EntryEdits(limit: TraceEntries.nameCount)
    }

    /// The store's disk: another one after a loss of power.
    var disk: SimulatedDisk

    /// The store.
    var engine: StoreEngine<SimulatedMedium>

    /// What cycles and scrubs may take.
    let limits: ReclaimLimits

    /// What has gone wrong, and how the store came out of it.
    var faults: TraceFaults

    /// What each session keeps; nil where none is open.
    private var holds = [Hold?](repeating: nil, count: TraceModel.sessionCount)

    /// The names of the documents stored so far, by their seeds.
    private var identities: [UInt64: ObjectID<SampleDocument>] = [:]

    /// A store on `disk`, which is made when the disk bears its mark.
    init(
        on disk: SimulatedDisk, limits: ReclaimLimits, faults: TraceFaults = TraceFaults()
    ) async throws(StoreFailure) {
        self.disk = disk
        self.limits = limits
        self.faults = faults
        engine = try await disk.openEngine()
        self.faults.start(on: disk)
    }

    /// The store on `disk`, a copy of the one `other` is on, with no session.
    init(on disk: SimulatedDisk, insteadOf other: borrowing EngineTarget) async throws(StoreFailure) {
        try await self.init(on: disk, limits: other.limits)
        identities = other.identities
        faults.explainsDamage = true
    }

    // MARK: - Sessions

    mutating func open(
        _ session: Int, on collection: Int, before limit: UInt64?
    ) async throws(TraceInterruption) -> UInt64 {
        do throws(StoreFailure) {
            let name = Self.name(ofCollection: collection)
            let revision: UInt64?

            if let limit {
                revision = try await engine.revision(before: limit, of: name)
            } else {
                revision = try await engine.head(of: name)?.revision
            }

            let entries = try await engine.revision(revision ?? 0, of: name)?.entries
            holds[session] = makeHold(on: collection, reading: entries)
            return revision ?? 0
        } catch {
            throw interruption(for: error)
        }
    }

    mutating func begin(_ session: Int, on collection: Int) async throws(TraceInterruption) -> UInt64 {
        try await open(session, on: collection, before: nil)
    }

    mutating func close(_ session: Int) {
        if let hold = holds[session].take() {
            engine.release(hold.entriesHolder)
            engine.release(hold.storedHolder)
        }
    }

    mutating func restore(before limit: UInt64, in session: Int) async throws(TraceInterruption) -> UInt64 {
        let collection = hold(session).collection
        close(session)
        return try await open(session, on: collection, before: limit)
    }

    mutating func commit(_ session: Int) async throws(TraceInterruption) -> UInt64 {
        let hold = hold(session)

        do throws(StoreFailure) {
            let row = try await engine.commit(
                hold.edits, onto: hold.entries, of: Self.name(ofCollection: hold.collection),
                keepsHistory: TraceModel.keepsHistory(hold.collection))
            disk.noteAnsweredCommit()
            let next = makeHold(on: hold.collection, reading: row.entries)
            close(session)
            holds[session] = next
            return row.revision
        } catch {
            throw interruption(for: error)
        }
    }

    mutating func reopen() async throws(TraceInterruption) {
        holds = [Hold?](repeating: nil, count: TraceModel.sessionCount)
        faults.endRefusal(on: disk)

        do throws(StoreFailure) {
            engine = try await disk.openEngine(provision: .existing)
        } catch {
            throw .wrong("the store does not open: \(error)")
        }

        // What it shows from now on has to stay, as the answer to a commit does.
        disk.noteAnsweredCommit()
        try await checkCopiesAreEqual()
    }

    // MARK: - Values

    mutating func put(
        _ document: TraceDocument, linkedTo origin: Int?, as name: Int, in session: Int
    ) async throws(TraceInterruption) {
        var value = Self.document(ofSeed: document.seed, byteCount: document.byteCount)
        value.origin = document.origin.flatMap { identities[$0.seed] }

        do throws(StoreFailure) {
            var known: [StoredLink] = []

            if let origin, case .set(let link) = try await change(of: origin, in: hold(session)) {
                known.append(link)
            }

            let link = try await engine.put(value, knowing: known)
            identities[document.seed] = ObjectID(link.digest)
            engine.pin(link, for: hold(session).storedHolder)
            set(name, to: .set(link), in: session)
        } catch {
            throw interruption(for: error)
        }
    }

    mutating func write(
        _ count: Int, seed: UInt64, at offset: UInt64, to name: Int, in session: Int
    ) async throws(TraceInterruption) {
        var bytes = [UInt8](repeating: 0, count: count)
        var span = bytes.mutableSpan
        TraceBytes.fill(&span, count: count, seed: seed, from: offset)

        do throws(StoreFailure) {
            let draft = try await draft(of: name, in: hold(session))
            let written = try await engine.write(
                StoreEngine.buffer(holding: bytes[...]), count: count, at: offset, to: draft)
            set(name, to: .draft(written), in: session)
        } catch {
            throw interruption(for: error)
        }
    }

    mutating func truncate(_ name: Int, to byteCount: UInt64, in session: Int) async throws(TraceInterruption) {
        do throws(StoreFailure) {
            let draft = try await draft(of: name, in: hold(session))
            set(name, to: .draft(try await engine.truncate(draft, to: byteCount)), in: session)
        } catch {
            throw interruption(for: error)
        }
    }

    mutating func rename(_ name: Int, to other: Int, in session: Int) async throws(TraceInterruption) {
        do throws(StoreFailure) {
            guard let change = try await change(of: name, in: hold(session)) else {
                throw .absent
            }

            set(other, to: change, in: session)
            set(name, to: .removed, in: session, keepingDraft: true)
        } catch {
            throw interruption(for: error)
        }
    }

    mutating func remove(_ name: Int, in session: Int) {
        set(name, to: .removed, in: session)
    }

    mutating func finds(
        _ value: TraceValue?, as name: Int, in session: Int
    ) async throws(TraceInterruption) -> Bool {
        do throws(StoreFailure) {
            let found = try await change(of: name, in: hold(session))

            switch (value, found) {
            case (nil, nil):
                return true
            case (.document(let document), .set(let link)) where !link.isLargeValue:
                return try await holds(document, at: link)
            case (.large(let large), .set(let link)) where link.isLargeValue:
                return try await holds(large, in: try await engine.largeValue(of: link))
            case (.large(let large), .draft(let draft)):
                return try await holds(large, in: draft.value)
            default:
                return false
            }
        } catch {
            throw interruption(for: error)
        }
    }

    // MARK: - What a session sees

    /// What `session` keeps.
    private func hold(_ session: Int) -> Hold {
        guard let hold = holds[session] else {
            preconditionFailure("a session is used that is not open")
        }

        return hold
    }

    /// A hold on `entries` of `collection`.
    private mutating func makeHold(on collection: Int, reading entries: StoredLink?) -> Hold {
        let hold = Hold(
            collection: collection, entries: entries, entriesHolder: engine.makePinHolder(),
            storedHolder: engine.makePinHolder())

        if let entries {
            engine.pin(entries, for: hold.entriesHolder)
        }

        return hold
    }

    /// What `name` stands for in `hold`, as a change that has another name stand for it; nil for nothing.
    private func change(of name: Int, in hold: Hold) async throws(StoreFailure) -> EntryEdits.Change? {
        let key = Self.name(ofEntry: name)

        if let change = hold.edits.change(of: key) {
            return change == .removed ? nil : change
        }

        return try await engine.value(of: key, in: hold.entries).map { .set($0) }
    }

    /// The large value `name` of `hold` as it is being changed; an empty one when there is none.
    private func draft(of name: Int, in hold: Hold) async throws(StoreFailure) -> LargeDraft {
        switch try await change(of: name, in: hold) {
        case .draft(let draft): return draft
        case .set(let link): return LargeDraft(of: try await engine.largeValue(of: link))
        case .removed, nil: return LargeDraft(of: .empty)
        }
    }

    /// Has `change` become of `name` in `session`, which no longer keeps the draft that `name` stood for, unless
    /// `keepingDraft` says that another name does now.
    private mutating func set(
        _ name: Int, to change: EntryEdits.Change, in session: Int, keepingDraft: Bool = false
    ) {
        let key = Self.name(ofEntry: name)
        let old = keepingDraft ? nil : Self.draftValue(in: holds[session]?.edits.change(of: key))
        let isRenamed = Self.draftValue(in: change).map { new in isKept(new, in: hold(session)) } ?? false
        precondition(holds[session]?.edits.set(key, to: change) == true, "a transaction changes too many names")
        engine.replacePin(
            of: old, with: isRenamed ? nil : Self.draftValue(in: change), for: hold(session).storedHolder)
    }

    /// Whether a name stands for `value` as a draft in `hold`, which keeps it then.
    private func isKept(_ value: LargeValue, in hold: Hold) -> Bool {
        (TraceEntries.documentNameCount..<TraceEntries.nameCount).contains {
            Self.draftValue(in: hold.edits.change(of: Self.name(ofEntry: $0))) == value
        }
    }

    /// The large value that `change` has a name stand for as a draft; nil when it is another change.
    private static func draftValue(in change: EntryEdits.Change?) -> LargeValue? {
        guard case .draft(let draft) = change else {
            return nil
        }

        return draft.value
    }

    // MARK: - Names and contents

    /// The name of collection `collection`.
    static func name(ofCollection collection: Int) -> StoreName {
        storeName("collection.\(collection)")
    }

    /// The name of entry `name`.
    static func name(ofEntry name: Int) -> StoreName {
        storeName("entry.\(name)")
    }

    /// The name that says `text`.
    private static func storeName(_ text: String) -> StoreName {
        guard let name = StoreName(text) else {
            preconditionFailure("a name of the tests is none")
        }

        return name
    }

    /// The document of `byteCount` bytes of `seed`, without its link.
    private static func document(ofSeed seed: UInt64, byteCount: Int) -> SampleDocument {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        var span = bytes.mutableSpan
        TraceBytes.fill(&span, count: byteCount, seed: seed, from: 0)
        return SampleDocument(title: "document", changeCount: Int64(seed), body: bytes)
    }

    /// Whether the object of `link` is `document`.
    private func holds(_ document: TraceDocument, at link: StoredLink) async throws(StoreFailure) -> Bool {
        let buffer = try engine.space.medium.makeBuffer(blockCount: link.blockCount)
        let read = try await engine.read(link, into: buffer).takeBuffer()
        let found = read.withBytes { bytes -> SampleDocument? in try? ObjectContents(in: bytes).decoded() }

        guard let found, found.changeCount == Int64(document.seed), found.body.count == document.byteCount,
            found.origin == document.origin.flatMap({ identities[$0.seed] })
        else {
            return false
        }

        return TraceBytes.match(found.body.span, 0..<document.byteCount, seed: document.seed, from: 0)
    }

    /// Whether `value` is `large`.
    private func holds(_ large: TraceLarge, in value: LargeValue) async throws(StoreFailure) -> Bool {
        guard value.byteCount == large.byteCount else {
            return false
        }

        let bytes = try await engine.bytes(of: value)
        return bytes.count == Int(large.byteCount) && large.holds(bytes.span, at: 0)
    }

    /// What `failure` is to a trace.
    func interruption(for failure: StoreFailure) -> TraceInterruption {
        guard !engine.hasEnded else {
            return .lost
        }

        switch failure {
        case .full: return .noRoom
        case .medium where faults.hasRefused(on: disk): return .failed
        case .damaged where faults.explainsDamage: return .failed
        default: return .wrong("the store says \(failure)")
        }
    }
}
