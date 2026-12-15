import Testing

@testable import StoreFormat

/// The bytes of the records a store of any size is made of, which are never to change.
struct StoreRecordTests {
    /// A link whose copies lie in `blocks`.
    private static func link(_ number: UInt8, at blocks: (Int, Int), hasLinks: Bool = true) -> StoredLink {
        StoredLink(
            digest: SHA256.digest(of: [number].span),
            places: LocationPair(
                primary: Locator(block: blocks.0, blockCount: 1, hasLinks: hasLinks),
                mirror: Locator(block: blocks.1, blockCount: 1, hasLinks: hasLinks)))
    }

    /// The seventh publication of a store, which made room after the commit of the sixth.
    private static var publication: Publication {
        Publication(
            generation: 7, blockCount: 768, freeBlockCount: 0x0203, sweptFreeBlockCount: 0x0204,
            map: .written(slot: 2, freeBlockCount: 0x0203, digest: SHA256.digest(of: [5].span)),
            predecessor: SHA256.digest(of: [6].span),
            state: UserState(generation: 6, heads: link(1, at: (10, 20))),
            previousState: UserState(generation: 4, heads: link(2, at: (11, 21))),
            histories: link(3, at: (12, 22)))
    }

    /// `value` as eight bytes, the lowest first.
    private static func bytes(_ value: UInt64) -> [UInt8] {
        (0..<8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }

    // MARK: - Publications

    @Test func aPublicationsBytesLieWhereTheFormatSays() {
        let bytes = SimulatedDisk.block { Self.publication.store(into: &$0) }
        #expect(Array(bytes[0..<16]) == Array("SWOSSTO1".utf8) + [2, 0, 0, 0, 0, 0, 0, 0])
        #expect(Array(bytes[16..<32]) == Self.bytes(7) + Self.bytes(768))
        #expect(Digest(in: bytes.span, at: 32) == SHA256.digest(of: [1].span), "the heads")
        #expect(Digest(in: bytes.span, at: 64) == SHA256.digest(of: bytes.span.extracting(0..<64)))
        #expect(Array(bytes[96..<112]) == Self.bytes(10 | 1 << 52) + Self.bytes(20 | 1 << 52))
        #expect(Array(bytes[112..<128]) == Self.bytes(0x0203) + Self.bytes(0x0204))
        #expect(Array(bytes[128..<136]) == Self.bytes(2 << 49 | 0x0203), "the top map's entry")
        #expect(Digest(in: bytes.span, at: 136) == SHA256.digest(of: [5].span))
        #expect(Digest(in: bytes.span, at: 168) == SHA256.digest(of: [6].span), "the publication before")
        #expect(Array(bytes[200..<216]) == Self.bytes(6) + Self.bytes(4))
        #expect(Digest(in: bytes.span, at: 216) == SHA256.digest(of: [2].span), "the heads before")
        #expect(Array(bytes[248..<264]) == Self.bytes(11 | 1 << 52) + Self.bytes(21 | 1 << 52))
        #expect(Digest(in: bytes.span, at: 264) == SHA256.digest(of: [3].span), "the histories")
        #expect(Array(bytes[296..<312]) == Self.bytes(12 | 1 << 52) + Self.bytes(22 | 1 << 52))
        #expect(Digest(in: bytes.span, at: 312) == SHA256.digest(of: bytes.span.extracting(0..<312)))
        #expect(bytes[344...].allSatisfy { $0 == 0 })
    }

    @Test func aPublicationReadsBackFromItsOwnSlotAlone() {
        let bytes = SimulatedDisk.block { Self.publication.store(into: &$0) }
        #expect(Publication.reading(bytes.span, ofSlot: 1) == .whole(Self.publication))
        #expect(Publication.reading(bytes.span, ofSlot: 0) == .broken)
        let blank = SimulatedBlocks.blank
        #expect(Publication.reading(blank.span, ofSlot: 0) == .blank)
        #expect(Self.publication.checksum == Digest(in: bytes.span, at: 312))

        for index in bytes.indices {
            var changed = bytes
            changed[index] ^= 0x10
            #expect(Publication.reading(changed.span, ofSlot: 1) == .broken, "byte \(index)")
        }
    }

    /// The stores of the first version, and of any after this, are known for what they are.
    @Test func anotherVersionsSuperblockIsUnsupported() {
        for version: UInt32 in [1, 3] {
            let other = SimulatedDisk.superblock(ofVersion: version)
            #expect(Publication.reading(other.span, ofSlot: 0) == .unsupported)
        }
    }

    // MARK: - Places

    @Test func aLocatorsBitsLieWhereTheFormatSays() {
        let locator = Locator(block: 0x1234, blockCount: 16, hasLinks: true, isFragmented: true)
        #expect(locator.rawValue == 0x003f_0000_0000_1234)
        #expect(Locator(rawValue: locator.rawValue) == locator)
        #expect(locator.blocks == 0x1234..<0x1235, "the descriptor's block alone")
        #expect(Locator(block: 7, blockCount: 3, hasLinks: false).blocks == 7..<10)
        #expect(Locator(block: StoreLayout.maximumBlockCount - 1, blockCount: 1, hasLinks: false).blockCount == 1)

        for impossible in [0, 1 << 54 | 5, 1 << 63] as [UInt64] {
            #expect(Locator(rawValue: impossible) == nil)
        }
    }

    /// Two copies that say different things of the object, or share a block, are none.
    @Test func aPairsCopiesAgreeAndLieApart() {
        let one = Locator(block: 40, blockCount: 2, hasLinks: false)
        let others = [
            (Locator(block: 42, blockCount: 2, hasLinks: false), true),
            (Locator(block: 41, blockCount: 2, hasLinks: false), false),
            (Locator(block: 50, blockCount: 1, hasLinks: false), false),
            (Locator(block: 50, blockCount: 2, hasLinks: true), false),
            (Locator(block: 50, blockCount: 2, hasLinks: false, isFragmented: true), false),
        ]

        for (other, isPair) in others {
            let bytes = Self.bytes(one.rawValue) + Self.bytes(other.rawValue)
            #expect((LocationPair(in: bytes.span, at: 0) != nil) == isPair, "\(other)")
        }

        #expect(LocationPair(in: (Self.bytes(one.rawValue) + Self.bytes(0)).span, at: 0)?.mirror == nil)
        #expect(LocationPair(in: (Self.bytes(0) + Self.bytes(one.rawValue)).span, at: 0) == nil)
    }

    // MARK: - Objects

    @Test func anObjectsSealLiesWhereTheFormatSays() throws {
        let child = Self.link(9, at: (30, 31), hasLinks: false)
        var encoder = LinkedEncoder()
        encoder.write(0x0102_0304 as UInt32)
        encoder.write(child)
        let object = StoreObject(schema: Schema(name: "test.object", version: 1), encoder)
        let contents = try object.contents()
        let places = Self.link(0, at: (8, 9)).places
        let bytes = SimulatedDisk.block { span in
            contents.store(into: &span)
            ObjectSeal.store(places, links: [child.places], after: contents.header, into: &span)
        }

        #expect(contents.header.objectByteCount == 100, "the header, one link and four bytes")
        #expect(LocationPair(in: bytes.span, at: 100) == child.places)
        #expect(bytes[116..<4048].allSatisfy { $0 == 0 })
        #expect(LocationPair(in: bytes.span, at: 4048) == places)
        #expect(Digest(in: bytes.span, at: 4064) == SHA256.digest(of: bytes.span.extracting(0..<4064)))

        let link = StoredLink(digest: contents.digest, places: places)
        let sealed = ObjectSeal.header(of: link, in: bytes.span)
        let header = try #require(sealed)
        let found = try StoreObject(header, in: bytes.span)
        #expect(found == object)

        // The same object sealed for another place is whole, and not the one meant.
        let elsewhere = StoredLink(digest: contents.digest, places: Self.link(0, at: (8, 10)).places)
        #expect(ObjectSeal.header(of: elsewhere, in: bytes.span) == nil)

        for index in bytes.indices {
            var changed = bytes
            changed[index] ^= 0x01
            #expect(ObjectSeal.header(of: link, in: changed.span) == nil, "byte \(index)")
        }
    }

    /// The seal may be what takes an object into its next block.
    @Test func anObjectsBlocksHaveRoomForItsSeal() throws {
        let schema = Schema(name: "test.object", version: 1)

        for (linkCount, payload, blockCount) in [
            (0, 3984, 1), (0, 3985, 2), (1, 3936, 1), (1, 3937, 2), (0, 65_424, 16), (512, 40_848, 16),
        ] {
            let header = try ObjectHeader(schema: schema, linkCount: linkCount, payloadByteCount: payload)
            #expect(header.blockCount == blockCount, "\(linkCount) links, \(payload) bytes")
        }

        for (linkCount, payload) in [(0, 65_425), (512, 40_849)] {
            #expect(throws: ObjectError.tooLarge) {
                try ObjectHeader(schema: schema, linkCount: linkCount, payloadByteCount: payload)
            }
        }

        #expect(LargeValue.chunkByteCount == 65_424)
    }

    @Test func aDescriptorListsThePiecesOfOneObject() throws {
        let places = LocationPair(
            primary: Locator(block: 50, blockCount: 5, hasLinks: false, isFragmented: true),
            mirror: Locator(block: 60, blockCount: 5, hasLinks: false, isFragmented: true))
        let object = StoredLink(digest: SHA256.digest(of: [4].span), places: places)
        let runs = [
            Locator(block: 70, blockCount: 2, hasLinks: false), Locator(block: 80, blockCount: 3, hasLinks: false),
        ]
        let descriptor = try #require(FragmentDescriptor(object: object, runs: runs))
        let bytes = SimulatedDisk.block { descriptor.store(into: &$0) }

        #expect(Array(bytes[0..<8]) == Array("SWOSFRG2".utf8))
        #expect(LocationPair(in: bytes.span, at: 8) == places)
        #expect(Digest(in: bytes.span, at: 24) == object.digest)
        #expect(Array(bytes[56..<80]) == Self.bytes(2) + runs.flatMap { Self.bytes($0.rawValue) })
        #expect(bytes[80..<4064].allSatisfy { $0 == 0 })
        #expect(Digest(in: bytes.span, at: 4064) == SHA256.digest(of: bytes.span.extracting(0..<4064)))
        #expect(FragmentDescriptor(of: object, in: bytes.span) == descriptor)

        for wrong in [
            [runs[0]], [runs[0], runs[0], Locator(block: 90, blockCount: 1, hasLinks: false)], [runs[1], runs[1]],
            [Locator(block: 49, blockCount: 2, hasLinks: false), runs[1]], [],
        ] {
            #expect(FragmentDescriptor(object: object, runs: wrong) == nil, "\(wrong)")
        }
    }

    // MARK: - Maps and marks

    @Test func aMapsBytesLieWhereTheFormatSays() throws {
        let layout = try #require(StoreLayout(blockCount: 101 * 32_256 + 1))
        var zone = AllocationMap(initial: MapPlace(level: 0, index: 1), in: layout)
        #expect(Array(zone.bytes[0..<24]) == Array("SWOSMAP2".utf8) + Self.bytes(3_257_857) + Self.bytes(0))
        #expect(Array(zone.bytes[24..<40]) == Self.bytes(1) + Self.bytes(32_256))
        #expect(zone.bytes[40...].allSatisfy { $0 == 0 }, "a zone of the pool alone is free")

        zone.occupy(9..<11)
        #expect(zone.bytes[65] == 0b110, "the lowest bit first")
        #expect(zone.zoneFreeBlockCount == 32_254)
        #expect(zone.freeRun(of: 9) == 0..<9)
        #expect(zone.freeRun(of: 10) == 11..<21)
        #expect(zone.freeRun(of: 32_246) == nil)

        let last = AllocationMap(initial: MapPlace(level: 0, index: 101), in: layout)
        #expect(last.zoneFreeBlockCount == 0, "its one block is a publication's")

        var above = AllocationMap(initial: MapPlace(level: 1, index: 1), in: layout)
        let entry = MapEntry.written(slot: 1, freeBlockCount: 5, digest: zone.digest)
        above.setEntry(1, to: entry)
        #expect(Array(above.bytes[104..<112]) == Self.bytes(1 << 49 | 5))
        #expect(Digest(in: above.bytes.span, at: 112) == zone.digest)
        #expect(try above.entry(0) == .initial)
        #expect(try above.entry(1) == entry)
        #expect(try AllocationMap(above.bytes.span, at: above.place, in: layout).bytes == above.bytes)
    }

    /// What a map may not say, though its checksum fits.
    @Test func aMapThatFreesAFixedBlockOrIsAnothersIsDamage() throws {
        let layout = try #require(StoreLayout(blockCount: 101 * 32_256 + 1))
        let first = AllocationMap(initial: MapPlace(level: 0, index: 0), in: layout)
        let above = AllocationMap(initial: MapPlace(level: 1, index: 1), in: layout)

        for (map, offset) in [(first, 64), (first, 24), (first, 45), (above, 64 + 2 * 40), (above, 64 + 7)] {
            var bytes = map.bytes
            bytes[offset] ^= 0xff
            #expect(throws: ObjectError.damaged, "byte \(offset) of level \(map.place.level)") {
                try AllocationMap(bytes.span, at: map.place, in: layout)
            }
        }
    }

    @Test func aFreshMarkSaysWhichExtentItIsFor() {
        let mark = FreshMark(firstBlock: 256, blockCount: 768)
        let bytes = SimulatedDisk.block { mark.store(into: &$0) }
        #expect(Array(bytes[0..<16]) == Array("SWOSNEW2".utf8) + [2, 0, 0, 0, 0, 16, 0, 0])
        #expect(Array(bytes[16..<32]) == Self.bytes(256) + Self.bytes(768))
        #expect(Digest(in: bytes.span, at: 32) == SHA256.digest(of: bytes.span.extracting(0..<32)))
        #expect(bytes[64...].allSatisfy { $0 == 0 })

        let others = [FreshMark(firstBlock: 0, blockCount: 768), FreshMark(firstBlock: 256, blockCount: 767)]
        #expect(mark.isIn(bytes.span) == true)
        #expect(others.contains { $0.isIn(bytes.span) } == false)
        #expect(FreshMark.isAny(bytes.span) == true)
        let blank = SimulatedBlocks.blank
        #expect(FreshMark.isAny(blank.span) == false)
    }

    // MARK: - Trees

    @Test func eachTreesNodesHoldAsManyRowsAsTheFormatSays() {
        #expect([EntryRow.leafCapacity, EntryRow.branchCapacity] == [49, 49])
        #expect([HistoryRow.leafCapacity, HistoryRow.branchCapacity] == [55, 71])
        #expect([CollectionRow.leafCapacity, CollectionRow.branchCapacity] == [38, 49])
        #expect([CollectionHistoryRow.leafCapacity, CollectionHistoryRow.branchCapacity] == [45, 49])
        #expect([ChunkRow.leafCapacity, ChunkRow.branchCapacity] == [71, 71])
    }

    @Test func aNodesPayloadIsTheFormats() {
        let link = Self.link(1, at: (8, 9))
        let names: [StoreName] = ["a", "b"]
        let name = { (name: StoreName) in Array(name.text.utf8) + [UInt8](repeating: 0, count: 31) }
        let prefix = { (height: UInt8, count: UInt8) in [height, 0, count, 0, 0, 0, 0, 0] as [UInt8] }

        let entries = TreeNode<EntryRow>.leaf(names.map { EntryRow(name: $0, value: link) }).encoded()
        #expect(entries.payload == prefix(0, 2) + name("a") + name("b"))
        #expect(entries.links == [link, link])
        #expect(entries.schema == Schema(name: "store.entries", version: 1))

        let history = TreeNode<HistoryRow>.leaf([
            HistoryRow(revision: 1, generation: 2, entries: nil), HistoryRow(revision: 3, generation: 5, entries: link),
        ]).encoded()
        #expect(history.payload == prefix(0, 2) + ([1, 2, 0, 3, 5, 1] as [UInt64]).flatMap(Self.bytes))
        #expect(history.links == [link])

        let collections = TreeNode<CollectionRow>.leaf([
            CollectionRow(name: "a", revision: 4, generation: 6, keepsHistory: true, entries: link)
        ]).encoded()
        #expect(collections.payload == prefix(0, 1) + name("a") + ([4, 6, 5] as [UInt64]).flatMap(Self.bytes))

        let histories = TreeNode<CollectionHistoryRow>.leaf([
            CollectionHistoryRow(name: "a", revisions: nil), CollectionHistoryRow(name: "b", revisions: link),
        ]).encoded()
        #expect(histories.payload == prefix(0, 2) + name("a") + Self.bytes(0) + name("b") + Self.bytes(1))

        let branch = TreeNode<ChunkRow>.branch(
            height: 3, [BranchRow(key: 0, child: link), BranchRow(key: 9, child: link)]
        ).encoded()
        #expect(branch.payload == prefix(3, 2) + Self.bytes(0) + Self.bytes(9))

        let root = HeadsRoot(collectionCount: 2, collections: StoredTree(root: link)).encoded()
        #expect(root.payload == Self.bytes(2))
        #expect(root.schema == Schema(name: "store.root", version: 1))

        let large = LargeValue(byteCount: 70_000, chunks: StoredTree(root: link)).encoded()
        #expect(large.payload == Self.bytes(70_000))
        #expect(large.links == [link])
    }
}
