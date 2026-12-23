import Testing

@testable import StoreFormat

/// Making room in a store beside transactions that write large values.
struct LargeValueReclaimTests {
    /// The collection.
    private static var files: StoreName { "files" }

    /// The limits a cycle runs under.
    private static let limits = [ReclaimLimits(), StoreEngine<SimulatedMedium>.smallLimits]

    /// Nothing that is reached is ever free, and at the end nothing else is in use, whatever the order of the
    /// calls and the steps of the cycles between them.
    @Test(arguments: 0..<8 as Range<UInt64>)
    func anythingMayHappenBetweenTwoSteps(seed: UInt64) async throws {
        var trace = try await LargeValueTrace(blockCount: 1536, seed: seed, limits: Self.limits[Int(seed % 2)])

        for round in 0..<1200 {
            try await trace.goOn()

            if round % 40 == 39 {
                try await trace.checkSessions()
            }
        }

        try await trace.finish()
        #expect(trace.cycleCount > 5 && trace.commitCount > 10, "\(trace.cycleCount), \(trace.commitCount)")
    }

    /// What a transaction wrote before a walk began and keeps is found, though a later write took its place among
    /// the pins before the walk came there, at whichever step: the walk looks under nothing that is newer.
    @Test(arguments: limits)
    func whatANewerRootSharesIsFound(limits: ReclaimLimits) async throws {
        let bytes = sampleBytes(3 * LargeValue.chunkByteCount, seed: 4)
        var isOver = false
        var count = 0

        while !isOver {
            let disk = SimulatedDisk.marked(blockCount: 768)
            var engine = try await disk.openEngine()
            let holder = engine.makePinHolder()
            var draft = try await engine.write(bytes, at: 0, to: LargeDraft(of: .empty))
            engine.replacePin(of: nil, with: draft.value, for: holder)
            engine.startReclaiming(limits)

            for _ in 0..<count where !isOver {
                isOver = try await engine.reclaim() != nil
            }

            for number in 0..<3 as Range<UInt64> {
                let old = draft.value
                draft = try await engine.write([9], at: number, to: draft)
                engine.replacePin(of: old, with: draft.value, for: holder)
                #expect(engine.pinnedLinks.count <= 2, "the one the walk began with, and the newest")
            }

            while engine.isReclaiming {
                _ = try await engine.reclaim()
            }

            try await engine.checkNothingReachedIsFree(on: disk, "after writes at step \(count)")
            #expect(try await engine.bytes(of: draft.value) == [9, 9, 9] + bytes[3...], "at step \(count)")
            #expect(engine.pinnedLinks == [draft.value.chunks.root])
            count += 1
        }

        #expect(count > 10)
    }

    /// A transaction writes one value over and over, many times what the store has room for: what it wrote over
    /// goes when room is made, and the pins stay one.
    @Test func whatAWriteReplacesMakesRoomForTheNext() async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var engine = try await disk.openEngine()
        let holder = engine.makePinHolder()
        var draft = LargeDraft(of: .empty)
        var refusalCount = 0

        for number in 0..<200 as Range<UInt64> {
            let bytes = sampleBytes(LargeValue.chunkByteCount, seed: number)
            let old = draft.value

            do {
                draft = try await engine.write(bytes, at: 0, to: draft)
            } catch StoreFailure.full(let needed) {
                refusalCount += 1
                #expect(needed > engine.freeBlockCount)
                #expect(try await engine.bytes(of: old) == sampleBytes(bytes.count, seed: number - 1), "as it was")
                try await engine.reclaimAll()
                draft = try await engine.write(bytes, at: 0, to: draft)
            }

            engine.replacePin(of: old, with: draft.value, for: holder)
            #expect(engine.pinnedLinks == [draft.value.chunks.root])
            #expect(draft.storedBlockCount == 18, "a piece, and both copies of its list")
        }

        #expect(refusalCount > 5)
        _ = try await engine.commit(draft, as: "file", of: Self.files)
        engine.release(holder)
        try await engine.reclaimAll()
        try await engine.checkNothingElseIsTaken(on: disk, "after the commit")
        let entries = try await engine.head(of: Self.files)?.entries
        let value = try #require(try await engine.largeValue(of: "file", in: entries))
        #expect(try await engine.bytes(of: value) == sampleBytes(LargeValue.chunkByteCount, seed: 199))
    }

    /// A client that was refused has to know how much room starting over takes: the pieces, and the list of them,
    /// which each write makes anew. Told less, it would start over and be refused at the same place for ever.
    @Test func aDraftCountsAllThatWritingItAgainTakes() async throws {
        let disk = SimulatedDisk.marked(blockCount: 8192)
        var engine = try await disk.openEngine()
        let free = engine.freeBlockCount
        var draft = LargeDraft(of: .empty)

        // Enough pieces for a list of two levels.
        for number in 0..<200 as Range<UInt64> {
            let bytes = sampleBytes(LargeValue.chunkByteCount, seed: number)
            draft = try await engine.write(bytes, at: draft.value.byteCount, to: draft)
            #expect(draft.storedBlockCount == free - engine.freeBlockCount, "after \(number + 1) pieces")
        }
    }

    /// A store filled with one value refuses the next piece whole, and one commit that takes it away and a cycle
    /// give everything back.
    @Test func aFullStoreRefusesAPieceWhole() async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var engine = try await disk.openEngine()
        let free = engine.freeBlockCount
        let holder = engine.makePinHolder()
        var draft = LargeDraft(of: .empty)
        var isFull = false

        while !isFull {
            let bytes = sampleBytes(LargeValue.chunkByteCount, seed: draft.value.byteCount)
            let old = draft.value
            let count = engine.freeBlockCount

            do {
                draft = try await engine.write(bytes, at: draft.value.byteCount, to: draft)
                engine.replacePin(of: old, with: draft.value, for: holder)
            } catch StoreFailure.full {
                #expect(engine.freeBlockCount == count, "nothing was taken")
                try await engine.reclaimAll()
                isFull = engine.freeBlockCount < count + 24
            }
        }

        #expect(draft.value.chunkCount > 20)
        engine.release(holder)
        _ = try await engine.commit(SampleDocument(title: "small"), as: "note", of: Self.files, keepsHistory: false)
        _ = try await engine.commit([.remove("note")], onto: nil, of: Self.files, keepsHistory: false)
        _ = try await engine.commit([], onto: nil, of: Self.files, keepsHistory: false)
        try await engine.reclaimAll()
        #expect(engine.freeBlockCount >= free - 8)
    }
}
