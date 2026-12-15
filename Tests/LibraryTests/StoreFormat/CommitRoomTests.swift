import Testing

@testable import StoreFormat

/// What a commit may take of the reserves, by what it does.
struct CommitRoomTests {
    /// The blocks of the nodes a commit writes here, and of those that keep the revision before it.
    private static let blockCount = 20
    private static let historyBlockCount = 10

    /// The last reserve.
    private static let emergencyReserve = StoreLayout.emergencyReserve

    /// What came of asking for room.
    private enum Outcome: Equatable {
        /// There is room, and the revision before is kept or not.
        case fits(keepsBefore: Bool)

        /// There is none unless so many blocks are free.
        case full(needing: Int)
    }

    /// What a commit of `kind` hears when `freeBlockCount` blocks are free.
    private static func ask(_ kind: CommitRoom.Kind, with freeBlockCount: Int) throws -> Outcome {
        let layout = try #require(StoreLayout(blockCount: 1_500))
        let room = CommitRoom(kind: kind, blockCount: blockCount, historyBlockCount: historyBlockCount)

        do throws(StoreFailure) {
            return .fits(keepsBefore: try room.keepsRevisionBefore(with: freeBlockCount, in: layout))
        } catch .full(let needing) {
            return .full(needing: needing)
        }
    }

    /// One that stores anything leaves both reserves whole, and keeps the revision before or is refused.
    @Test func anOrdinaryCommitLeavesBothReserves() throws {
        let layout = try #require(StoreLayout(blockCount: 1_500))
        let needed = 30 + layout.workingReserve + Self.emergencyReserve
        #expect(try Self.ask(.ordinary, with: needed) == .fits(keepsBefore: true))
        #expect(try Self.ask(.ordinary, with: needed - 1) == .full(needing: needed))
    }

    /// Removals leave the last reserve. They let the revision before go only when there is no room for it.
    @Test func removalsLeaveTheLastReserve() throws {
        let reserve = Self.emergencyReserve
        #expect(try Self.ask(.removal, with: 30 + reserve) == .fits(keepsBefore: true))
        #expect(try Self.ask(.removal, with: 29 + reserve) == .fits(keepsBefore: false))
        #expect(try Self.ask(.removal, with: 20 + reserve) == .fits(keepsBefore: false))
        #expect(try Self.ask(.removal, with: 19 + reserve) == .full(needing: 20 + reserve))
    }

    /// The removal of one name takes what there is, without the revision before.
    @Test func oneRemovalTakesTheLastReserve() throws {
        #expect(try Self.ask(.lastRemoval, with: 30 + Self.emergencyReserve) == .fits(keepsBefore: true))
        #expect(try Self.ask(.lastRemoval, with: 29 + Self.emergencyReserve) == .fits(keepsBefore: false))
        #expect(try Self.ask(.lastRemoval, with: 20) == .fits(keepsBefore: false))
        #expect(try Self.ask(.lastRemoval, with: 19) == .full(needing: 20))
    }
}
