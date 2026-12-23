import SiteFormat
import Store
import Transport
import someOS

/// One accepted stream of the publisher: it reads one request, does it, and answers with one line.
///
/// An actor, so that the stream can move into the task that serves it: the task takes it out once, and uses it
/// alone.
actor PublisherSession {
    private var stream: ByteStream?
    private let tools: PublisherTools

    init(_ stream: consuming ByteStream, tools: PublisherTools) {
        self.stream = .some(stream)
        self.tools = tools
    }

    /// Does what the stream asks. A client that is gone gets no answer, and what it sent is dropped.
    func run() async {
        guard let stream = stream.take() else {
            return
        }

        var input = PublicationInput(stream, using: tools)

        if let answer = await answer(to: &input) {
            await input.finish(with: answer, using: tools)
        }
    }

    /// The answer to what `input` asks, once that is done or refused; nil when nobody waits for one.
    private func answer(to input: inout PublicationInput) async -> PublisherAnswer? {
        do throws(PublisherError) {
            guard case .request(let request)? = try await input.next(using: tools) else {
                return nil
            }

            let collection = try await tools.desk.take()
            let answer: PublisherAnswer?

            do throws(PublisherError) {
                answer = try await perform(request, from: &input, in: collection)
            } catch {
                answer = await self.answer(to: error, in: collection)
            }

            await tools.desk.giveBack()
            return answer
        } catch {
            return Self.answer(to: error)
        }
    }

    // MARK: - Requests

    /// Does what `request` asks of the site in `collection`, with the files from `input`.
    private func perform(
        _ request: PublicationRequest, from input: inout PublicationInput, in collection: SiteCollection
    ) async throws(PublisherError) -> PublisherAnswer {
        switch request {
        case .publish(let list, let expected):
            input.allowTime(forBytes: list.byteCount, using: tools)
            let transaction = try await begin(expecting: expected, in: collection)
            return .published(try await publish(list, from: &input, on: transaction))

        case .rollBack(let revision, let expected):
            _ = try await input.next(using: tools)
            let transaction = try await begin(expecting: expected, in: collection)
            return .published(try await rollBack(to: revision, on: transaction, in: collection))

        case .state:
            _ = try await input.next(using: tools)
            return try await state(of: collection)
        }
    }

    /// A transaction on top of the newest revision, which must be `expected` if that is given.
    private func begin(
        expecting expected: UInt64?, in collection: SiteCollection
    ) async throws(PublisherError) -> Transaction {
        let transaction = try await openTransaction(in: collection)

        guard expected == nil || expected == transaction.base else {
            throw .refused(.otherRevision(transaction.base))
        }

        return transaction
    }

    /// A transaction on top of the newest revision, whichever that is.
    private func openTransaction(in collection: SiteCollection) async throws(PublisherError) -> Transaction {
        do throws(StoreError) {
            return try await collection.store.begin()
        } catch {
            throw .store(error)
        }
    }

    /// Makes the files of `list`, whose bytes come from `input`, the next revision, and returns its number. The
    /// input ends whole before anything is committed.
    private func publish(
        _ list: PublishedList, from input: inout PublicationInput, on transaction: consuming Transaction
    ) async throws(PublisherError) -> UInt64 {
        var update: SiteUpdate

        do throws(StoreError) {
            update = try await SiteUpdate(to: list, on: transaction, using: tools)
        } catch {
            throw .store(error)
        }

        while let event = try await input.next(using: tools) {
            do throws(StoreError) {
                try await update.take(event, from: input)
            } catch {
                throw .store(error)
            }
        }

        do throws(StoreError) {
            return try await update.commit()
        } catch {
            throw .store(error)
        }
    }

    /// Makes `revision`, or the one before the newest when that is nil, the next revision again, and returns its
    /// number. History only grows.
    private func rollBack(
        to revision: UInt64?, on transaction: consuming Transaction, in collection: SiteCollection
    ) async throws(PublisherError) -> UInt64 {
        var transaction = transaction
        let target = try await target(revision, before: transaction.base, in: collection)
        let isSite: Bool

        do throws(StoreError) {
            try await transaction.restore(revision: target)
            isSite = try await SiteManifest.read(in: transaction, using: tools.allowance) != nil
        } catch {
            throw .store(error)
        }

        guard isSite else {
            throw .refused(.notASite)
        }

        do throws(StoreError) {
            return try await transaction.commit().revision
        } catch {
            throw .store(error)
        }
    }

    /// The revision to go back to: `revision`, or the newest before `base` when that is nil.
    private func target(
        _ revision: UInt64?, before base: UInt64, in collection: SiteCollection
    ) async throws(PublisherError) -> UInt64 {
        if let revision {
            return revision
        }

        let previous: UInt64?

        do throws(StoreError) {
            previous = try await collection.store.revision(before: base)
        } catch {
            throw .store(error)
        }

        guard let previous else {
            throw .refused(.nothingBefore)
        }

        return previous
    }

    /// Which revision the site in `collection` is at.
    private func state(of collection: SiteCollection) async throws(PublisherError) -> PublisherAnswer {
        do throws(StoreError) {
            let snapshot = try await collection.store.snapshot()

            guard snapshot.revision > 0 else {
                return .empty
            }

            guard let manifest = try await SiteManifest.read(in: snapshot, using: tools.allowance) else {
                return .unreadable(snapshot.revision)
            }

            return .current(snapshot.revision, publication: manifest.publication)
        } catch {
            throw .store(error)
        }
    }

    // MARK: - Failures

    /// The answer to a request that failed with `error`. When the store is making room, it comes once there is
    /// some: the transaction is over by then, and all that it had stored is free too.
    private func answer(to error: PublisherError, in collection: SiteCollection) async -> PublisherAnswer? {
        guard case .store(.reclaiming(let ticket)) = error else {
            return Self.answer(to: error)
        }

        do throws(StoreError) {
            try await collection.store.waitForSpace(ticket)
            return .retry
        } catch {
            return .refused(PublisherRefusal(error))
        }
    }

    /// The answer to a request that failed with `error` and left nothing to do.
    private static func answer(to error: PublisherError) -> PublisherAnswer? {
        switch error {
        case .clientGone: nil
        case .refused(let refusal): .refused(refusal)
        case .store(.outcomeUnknown(let base)): .unknown(base: base)
        case .store(let error): .refused(PublisherRefusal(error))
        }
    }
}
