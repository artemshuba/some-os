import Store
import StoreFormat
import SwiftOS

/// What a client may not ask of a large value, each of which must be an error that changes nothing.
struct Misuse: ~Copyable {
    /// A name nothing stands for.
    private static var absent: LargeKey { LargeKey("nothing") }

    /// The collection, which holds a film and its title.
    private let reel: Reel

    /// The requests to the collection of `reel`.
    init(of reel: Reel) {
        self.reel = reel
    }

    /// Whether each is refused as it should be, in a transaction that still reads the film after that.
    func isRefused() async throws(StoreError) -> Bool {
        var transaction = try await reel.store.begin()
        let end = Film.byteCount
        var errors: [StoreError?] = []

        errors.append(
            await error(of: { () async throws(StoreError) in
                _ = try await transaction.read(Key<Title>(Reel.film.name), using: self.reel.allowance)
            }))
        errors.append(
            await error(of: { () async throws(StoreError) in
                _ = try await transaction.length(of: LargeKey(Reel.title.name))
            }))
        errors.append(
            await error(of: { () async throws(StoreError) in
                let pages = try self.reel.pages(holding: Take(0), at: 0, count: 1)
                try await transaction.write(Reel.film, at: end + 1, count: 1, from: pages)
            }))
        errors.append(
            await error(of: { () async throws(StoreError) in
                let pages = try self.reel.pages(holding: Take(0), at: 0, count: 1)
                try await transaction.write(Reel.film, at: 0, count: pages.byteCount + 1, from: pages)
            }))
        errors.append(
            await error(of: { () async throws(StoreError) in
                try await transaction.truncate(Reel.film, to: end + 1)
            }))
        errors.append(
            await error(of: { () async throws(StoreError) in
                try await transaction.truncate(Self.absent, to: 0)
            }))
        errors.append(
            await error(of: { () async throws(StoreError) in
                try await transaction.rename(Self.absent, to: Reel.film)
            }))

        let expected: [StoreError?] = [
            .wrongSchema, .wrongSchema, .outOfRange, .outOfRange, .outOfRange, .noSuchValue, .noSuchValue,
        ]
        let past = try await transaction.read(Reel.film, at: end, count: 1, using: reel.allowance)
        let absentLength = try await transaction.length(of: Self.absent)
        let length = try await transaction.length(of: Reel.film)
        return errors == expected && past.byteCount == 0 && absentLength == nil && length == end
    }

    /// The error that `work` throws; nil when it throws none.
    private func error(of work: () async throws(StoreError) -> Void) async -> StoreError? {
        do throws(StoreError) {
            try await work()
            return nil
        } catch {
            return error
        }
    }
}
