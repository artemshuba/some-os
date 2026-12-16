import Store
import StoreFormat
import SwiftOS

/// The streamer's collection, as one life of the storage domain serves it.
///
/// A class: the task that is cancelled uses it beside the one that started that.
final class Reel: Sendable {
    /// The film as it was shot, the cut, and what they are called.
    static var film: LargeKey { LargeKey("film") }
    static var cut: LargeKey { LargeKey("cut") }
    static var title: Key<Title> { Key("title") }
    static var cutTitle: Key<Title> { Key("cut title") }

    /// What is written over again and again, and never committed.
    private static var rehearsal: LargeKey { LargeKey("rehearsal") }

    /// How many pieces that has, and how often each is written: more than the store's disk has room for.
    private static let rehearsedPieceCount = 16
    private static let rehearsalCount = 42

    /// The number of the rehearsals' first take, which no film's is.
    private static let firstRehearsedTake: UInt64 = 0x1_0000_0000

    /// The pages of one call's buffer.
    private static var transferPageCount: Int {
        StoreGeometry.blockCount(for: LargeKey.maximumTransferByteCount)
    }

    /// The right to the collection.
    let store: Store

    /// The pages the values are read into and written from.
    let allowance: PageAllowance

    /// The collection that `right` is to, with values in pages of `allowance`.
    init(_ right: consuming Sender<StoreRequest>, using allowance: consuming PageAllowance) {
        store = Store(right)
        self.allowance = allowance
    }

    // MARK: - The commits

    /// Commits `film` as it was shot, beside what is there.
    func shoot(_ film: Film) async throws(StoreError) {
        try await waiting { () async throws(StoreError) in
            var transaction = try await self.store.begin()
            try await self.write(film.shot, 0..<Film.byteCount, to: Self.film, in: &transaction)
            try await transaction.set(Self.title, to: Title(film.number), using: self.allowance)
            _ = try await transaction.commit()
        }
    }

    /// Commits `film` cut, under the name of the last one's cut. Returns whether the transaction read its own
    /// changes before that.
    func cut(_ film: Film) async throws(StoreError) -> Bool {
        var isRight = false

        try await waiting { () async throws(StoreError) in
            var transaction = try await self.store.begin()
            try await self.write(film.change, Film.changed, to: Self.film, in: &transaction)
            try await transaction.truncate(Self.film, to: Film.keptByteCount)
            try await self.write(
                film.ending, Film.keptByteCount..<Film.cutByteCount, to: Self.film, in: &transaction)
            try await transaction.rename(Self.film, to: Self.cut)
            try await transaction.rename(Self.title, to: Self.cutTitle)

            let count = LargeKey.maximumTransferByteCount
            let start = Film.changed.lowerBound
            let middle = try await transaction.read(Self.cut, at: start, count: count, using: self.allowance)
            isRight = middle.withBytes { $0.count == count && film.holds($0, at: start) }
            isRight = try await transaction.length(of: Self.film) == nil && isRight
            isRight = try await transaction.length(of: Self.cut) == film.byteCount && isRight
            _ = try await transaction.commit()
        }

        return isRight
    }

    /// Writes one value over and over in a transaction that is never committed, more than the disk has room for.
    /// Returns whether it then holds what it was written last.
    func rehearse() async throws(StoreError) -> Bool {
        let byteCount = UInt64(Self.rehearsedPieceCount * LargeKey.maximumTransferByteCount)
        var transaction = try await store.begin()
        var take = Take(Self.firstRehearsedTake)

        for number in 0..<Self.rehearsalCount {
            take = Take(Self.firstRehearsedTake + UInt64(number))
            try await write(take, 0..<byteCount, to: Self.rehearsal, in: &transaction)
        }

        for offset in stride(from: 0, to: byteCount, by: LargeKey.maximumTransferByteCount) {
            let found = try await transaction.read(
                Self.rehearsal, at: offset, count: LargeKey.maximumTransferByteCount, using: allowance)
            let isRight = found.withBytes { bytes in
                bytes.count == LargeKey.maximumTransferByteCount
                    && bytes.indices.allSatisfy { bytes[$0] == take[offset + UInt64($0)] }
            }

            guard isRight else {
                return false
            }
        }

        return true
    }

    /// Whether a transaction that wrote over the end of `film`, cut that off and then went back to the revision it
    /// started from reads the film as it was. It is dropped.
    func goesBack(to film: Film) async throws(StoreError) -> Bool {
        var transaction = try await store.begin()
        let start = film.byteCount - UInt64(LargeKey.maximumTransferByteCount)
        try await write(film.change, start..<film.byteCount, to: Self.film, in: &transaction)
        try await transaction.truncate(Self.film, to: film.byteCount - 1)
        try await transaction.restore(revision: transaction.base)

        let count = LargeKey.maximumTransferByteCount
        let end = try await transaction.read(Self.film, at: start, count: count, using: allowance)
        return end.withBytes { $0.count == count && film.holds($0, at: start) }
    }

    // MARK: - Writing

    /// Writes the bytes `range` of `take` to the same place of `key` in `transaction`, a call at a time, and
    /// waits for room where it is refused, with the transaction open.
    func write(
        _ take: Take, _ range: Range<UInt64>, to key: LargeKey, in transaction: inout Transaction
    ) async throws(StoreError) {
        var offset = range.lowerBound

        while offset < range.upperBound {
            let count = min(LargeKey.maximumTransferByteCount, Int(range.upperBound - offset))

            do throws(StoreError) {
                try await transaction.write(
                    key, at: offset, count: count, from: try pages(holding: take, at: offset, count: count))
                offset += UInt64(count)
            } catch {
                try await wait(after: error)
            }
        }
    }

    /// Pages with the `count` bytes of `take` from `offset` on.
    func pages(holding take: Take, at offset: UInt64, count: Int) throws(StoreError) -> PageBuffer {
        guard var pages = try? allowance.take(pages: Self.transferPageCount) else {
            throw .outOfResources
        }

        pages.withMutableBytes { take.fill(&$0, count: count, from: offset) }
        return pages
    }

    /// Does `work`, again from its start when it is refused for want of room, once there is some.
    private func waiting(_ work: () async throws(StoreError) -> Void) async throws(StoreError) {
        while true {
            do throws(StoreError) {
                return try await work()
            } catch {
                try await wait(after: error)
            }
        }
    }

    /// Waits for the room that `error` says is being made.
    ///
    /// - Throws: `error` when it says something else.
    private func wait(after error: StoreError) async throws(StoreError) {
        guard case .reclaiming(let ticket) = error else {
            throw error
        }

        try await store.waitForSpace(ticket)
    }

    // MARK: - Reading

    /// Whether `snapshot` holds what its revision was committed with, and nothing else of that.
    func isWhole(_ snapshot: borrowing Snapshot) async throws(StoreError) -> Bool {
        let film = Film(of: snapshot.revision)
        let cut = film.isCut ? film : Film(number: film.number - 1, isCut: true)
        let isFilmRight = try await holds(film.isCut ? nil : film, as: Self.film, Self.title, in: snapshot)
        let isCutRight = try await holds(cut.number > 0 ? cut : nil, as: Self.cut, Self.cutTitle, in: snapshot)
        return isFilmRight && isCutRight
    }

    /// Whether `key` and `title` stand for all of `film` in `snapshot`, or for nothing when that is nil.
    private func holds(
        _ film: Film?, as key: LargeKey, _ title: Key<Title>, in snapshot: borrowing Snapshot
    ) async throws(StoreError) -> Bool {
        let byteCount = try await snapshot.length(of: key)
        let found = try await snapshot.read(title, using: allowance)

        guard let film else {
            return byteCount == nil && found == nil
        }

        guard byteCount == film.byteCount, found == Title(film.number) else {
            return false
        }

        for offset in stride(from: 0, to: film.byteCount, by: LargeKey.maximumTransferByteCount) {
            let count = LargeKey.maximumTransferByteCount
            let bytes = try await snapshot.read(key, at: offset, count: count, using: allowance)
            let expectedCount = min(UInt64(count), film.byteCount - offset)

            guard bytes.withBytes({ $0.count == Int(expectedCount) && film.holds($0, at: offset) }) else {
                return false
            }
        }

        return true
    }
}
