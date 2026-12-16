import Store
import StoreFormat
import StoreTrace
import SwiftOS

/// The storage domain as what a trace runs on: every step is a client's request, and nothing is known of the disk.
struct ServedStore: ~Copyable, TraceTarget {
    /// The trace's collections.
    private let collections: [ReplayedCollection]

    /// Its sessions.
    private let sessions: [ReplayedSession]

    /// The pages that values are read into and written from.
    private let allowance: PageAllowance

    /// The store that serves `collections`, with values in pages of `allowance`.
    init(_ collections: [ReplayedCollection], using allowance: consuming PageAllowance) {
        self.collections = collections
        self.allowance = allowance
        var sessions: [ReplayedSession] = []

        for _ in 0..<TraceModel.sessionCount {
            sessions.append(ReplayedSession())
        }

        self.sessions = sessions
    }

    // MARK: - Sessions

    mutating func open(
        _ session: Int, on collection: Int, before limit: UInt64?
    ) async throws(TraceInterruption) -> UInt64 {
        let opened = sessions[session]
        opened.collection = collection

        do throws(StoreError) {
            let snapshot = try await collections[collection].snapshot(before: limit)
            let revision = snapshot.revision
            opened.snapshot = consume snapshot
            return revision
        } catch {
            throw Self.interruption(for: error, in: opened)
        }
    }

    mutating func begin(_ session: Int, on collection: Int) async throws(TraceInterruption) -> UInt64 {
        let opened = sessions[session]
        opened.collection = collection

        do throws(StoreError) {
            let transaction = try await collections[collection].begin()
            let base = transaction.base
            opened.transaction = consume transaction
            return base
        } catch {
            throw Self.interruption(for: error, in: opened)
        }
    }

    /// Ends `session`. One that found no room waits until the storage domain is done making some.
    mutating func close(_ session: Int) async {
        let closed = sessions[session]
        closed.transaction = nil
        closed.snapshot = nil

        if let ticket = closed.ticket.take() {
            await collections[closed.collection].wait(with: ticket)
        }
    }

    mutating func restore(before limit: UInt64, in session: Int) async throws(TraceInterruption) -> UInt64 {
        let restored = sessions[session]

        do throws(StoreError) {
            return try await collections[restored.collection].restore(&restored.transaction, before: limit)
        } catch {
            throw Self.interruption(for: error, in: restored)
        }
    }

    mutating func commit(_ session: Int) async throws(TraceInterruption) -> UInt64 {
        let committed = sessions[session]

        guard let transaction = committed.transaction.take() else {
            throw .wrong("a session commits that has no transaction")
        }

        do throws(StoreError) {
            let snapshot = try await transaction.commit()
            let revision = snapshot.revision
            committed.snapshot = consume snapshot
            return revision
        } catch {
            throw Self.interruption(for: error, in: committed)
        }
    }

    mutating func reopen() async throws(TraceInterruption) {
        for session in sessions {
            session.transaction = nil
            session.snapshot = nil
            session.ticket = nil
        }

        for collection in collections {
            guard await collection.takeNextRight() else {
                throw .wrong("the storage domain has no next life")
            }
        }
    }

    /// Nothing: what is no client's happens to the storage domain by itself.
    mutating func disturb(_ step: TraceStep, _ model: TraceModel) {}

    // MARK: - Changes

    mutating func put(
        _ document: TraceDocument, linkedTo origin: Int?, as name: Int, in session: Int
    ) async throws(TraceInterruption) {
        do throws(StoreError) {
            var link: ObjectID<Record>?

            // Reading it is what lets this session link to it.
            if let origin,
                let record = try await sessions[session].transaction?.read(
                    Self.key(origin), using: allowance)
            {
                link = try Self.identity(of: record)
            }

            try await sessions[session].transaction?.set(
                Self.key(name), to: Record(document, linkedTo: link), using: allowance)
        } catch {
            throw Self.interruption(for: error, in: sessions[session])
        }
    }

    mutating func write(
        _ count: Int, seed: UInt64, at offset: UInt64, to name: Int, in session: Int
    ) async throws(TraceInterruption) {
        let pageCount = max(1, StoreGeometry.blockCount(for: count))

        guard var pages = try? allowance.take(pages: pageCount) else {
            throw .wrong("the replayer has no pages left")
        }

        pages.withMutableBytes { TraceBytes.fill(&$0, count: count, seed: seed, from: offset) }

        do throws(StoreError) {
            _ = try await sessions[session].transaction?.write(
                Self.largeKey(name), at: offset, count: count, from: pages)
        } catch {
            throw Self.interruption(for: error, in: sessions[session])
        }
    }

    mutating func truncate(_ name: Int, to byteCount: UInt64, in session: Int) async throws(TraceInterruption) {
        do throws(StoreError) {
            try await sessions[session].transaction?.truncate(Self.largeKey(name), to: byteCount)
        } catch {
            throw Self.interruption(for: error, in: sessions[session])
        }
    }

    mutating func rename(_ name: Int, to other: Int, in session: Int) async throws(TraceInterruption) {
        do throws(StoreError) {
            if name < TraceEntries.documentNameCount {
                try await sessions[session].transaction?.rename(Self.key(name), to: Self.key(other))
            } else {
                try await sessions[session].transaction?.rename(Self.largeKey(name), to: Self.largeKey(other))
            }
        } catch {
            throw Self.interruption(for: error, in: sessions[session])
        }
    }

    mutating func remove(_ name: Int, in session: Int) async throws(TraceInterruption) {
        do throws(StoreError) {
            try await sessions[session].transaction?.remove(Self.key(name))
        } catch {
            throw Self.interruption(for: error, in: sessions[session])
        }
    }

    // MARK: - Reading

    mutating func finds(
        _ value: TraceValue?, as name: Int, in session: Int
    ) async throws(TraceInterruption) -> Bool {
        let opened = sessions[session]

        do throws(StoreError) {
            switch opened.transaction {
            case .some(let transaction): return try await finds(value, as: name, in: transaction)
            case .none: break
            }

            switch opened.snapshot {
            case .some(let snapshot): return try await finds(value, as: name, in: snapshot)
            case .none: return false
            }
        } catch {
            throw Self.interruption(for: error, in: opened)
        }
    }

    /// Whether `name` stands for `value`, all of it, in `view`.
    private func finds<View: StoreView & ~Copyable>(
        _ value: TraceValue?, as name: Int, in view: borrowing View
    ) async throws(StoreError) -> Bool {
        switch value {
        case .document(let document):
            guard let record = try await view.read(Self.key(name), using: allowance),
                record.holds(document.byteCount, of: document.seed), (record.origin == nil) == (document.origin == nil)
            else {
                return false
            }

            guard let origin = document.origin, let link = record.origin else {
                return true
            }

            return try await view.read(link, using: allowance).holds(origin.byteCount, of: origin.seed)
        case .large(let large):
            return try await finds(large, as: Self.largeKey(name), in: view)
        case nil where name < TraceEntries.documentNameCount:
            return try await view.read(Self.key(name), using: allowance) == nil
        case nil:
            return try await view.length(of: Self.largeKey(name)) == nil
        }
    }

    /// Whether `key` stands for `large`, all of it, in `view`.
    private func finds<View: StoreView & ~Copyable>(
        _ large: TraceLarge, as key: LargeKey, in view: borrowing View
    ) async throws(StoreError) -> Bool {
        guard try await view.length(of: key) == large.byteCount else {
            return false
        }

        var offset: UInt64 = 0

        while offset < large.byteCount {
            let bytes = try await view.read(
                key, at: offset, count: LargeKey.maximumTransferByteCount, using: allowance)

            guard bytes.byteCount > 0, bytes.withBytes({ large.holds($0, at: offset) }) else {
                return false
            }

            offset += UInt64(bytes.byteCount)
        }

        return true
    }

    // MARK: - Names and refusals

    /// The name that says `text`.
    static func storeName(_ text: String) -> StoreName {
        guard let name = StoreName(text) else {
            preconditionFailure("a name of the replayer is none")
        }

        return name
    }

    /// The key of the document `name`.
    private static func key(_ name: Int) -> Key<Record> {
        Key(storeName("entry.\(name)"))
    }

    /// The key of the large value `name`.
    private static func largeKey(_ name: Int) -> LargeKey {
        LargeKey(storeName("entry.\(name)"))
    }

    /// The name of the object that holds `record`.
    private static func identity(of record: Record) throws(StoreError) -> ObjectID<Record> {
        guard let identity = try? ObjectID(of: record) else {
            throw .tooLarge
        }

        return identity
    }

    /// What `error` in `session` is to a trace.
    private static func interruption(for error: StoreError, in session: ReplayedSession) -> TraceInterruption {
        switch error {
        case .closed, .outcomeUnknown:
            return .lost
        case .reclaiming(let ticket):
            session.ticket = ticket
            return .noRoom
        case .full, .tooMany:
            return .noRoom
        case .unavailable:
            return .failed
        case .damaged:
            return .wrong("the store says that something is damaged")
        case .noSuchValue, .wrongSchema, .outOfRange, .notReached, .noSuchRevision:
            return .wrong("the store does not have what it was given")
        default:
            return .wrong("the store refuses what a client may do")
        }
    }
}
