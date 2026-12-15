import Testing

@testable import StoreFormat

struct ObjectTests {
    /// A document stored before its type gained a second version.
    private struct FirstDocument: StoredValue {
        static var schema: Schema { Schema(name: "sample.document", version: 1) }

        let title: String

        init(title: String) {
            self.title = title
        }

        init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
            title = try decoder.readString()
        }

        func encode(into encoder: inout ObjectEncoder) {
            encoder.write(title)
        }
    }

    /// A document from a program newer than this one.
    private struct NextDocument: StoredValue {
        static var schema: Schema { Schema(name: "sample.document", version: 3) }

        init() {}

        init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {}

        func encode(into encoder: inout ObjectEncoder) {}
    }

    /// A document with a value of every kind, and a link.
    private static var document: SampleDocument {
        var document = SampleDocument(title: "Привет", changeCount: -5, isFinished: true, body: [0, 1, 255])
        document.origin = ObjectID(SHA256.digest(of: [1, 2, 3].span))
        return document
    }

    /// The bytes of the object that holds `value`, with `fill` bytes after it.
    private static func bytes<Value: StoredValue>(of value: Value, fill: Int = 0) throws -> [UInt8] {
        let contents = try ObjectContents(encoding: value)
        var bytes = [UInt8](repeating: 0xff, count: contents.header.objectByteCount + fill)
        var span = bytes.mutableSpan
        contents.store(into: &span)
        return bytes
    }

    /// Reads a document from `payload` and `links`, and checks that nothing is left of them.
    private static func readWhole(payload: [UInt8], links: [Digest]) throws(ObjectError) {
        var decoder = ObjectDecoder(payload: payload, links: links)
        _ = try SampleDocument(from: &decoder, version: SampleDocument.schema.version)
        try decoder.finish()
    }

    @Test func aValueReadsBackEqual() throws {
        let bytes = try Self.bytes(of: Self.document, fill: 10)

        #expect(try ObjectContents(in: bytes.span).decoded(as: SampleDocument.self) == Self.document)
    }

    /// Whoever knows a value works out the name a store gives it.
    @Test func aValuesNameIsTheDigestOfItsObject() throws {
        let bytes = try Self.bytes(of: Self.document)

        #expect(try ObjectID(of: Self.document).digest == SHA256.digest(of: bytes.span))
    }

    /// The format's offsets, which are never to change.
    @Test func anObjectsBytesLieWhereTheFormatSays() throws {
        let bytes = try Self.bytes(of: Self.document)

        // The title with its length, the count, the two truth values and the body with its length.
        let payloadByteCount = (4 + 12) + 8 + 1 + (4 + 3) + 1
        let name = Array("sample.document".utf8)

        #expect(bytes.count == 64 + 32 + payloadByteCount)
        #expect(Array(bytes[0..<8]) == Array("SWOSOBJ1".utf8))
        #expect(Array(bytes[8..<12]) == [UInt8(bytes.count), 0, 0, 0], "the object's size")
        #expect(Array(bytes[12..<16]) == [1, 0, 0, 0], "the number of links")
        #expect(Array(bytes[16..<48]) == name + [UInt8](repeating: 0, count: 32 - name.count), "the schema's name")
        #expect(Array(bytes[48..<52]) == [2, 0, 0, 0], "the schema's version")
        #expect(Array(bytes[52..<64]) == [UInt8](repeating: 0, count: 12), "the bytes kept for later")
        #expect(Digest(in: bytes.span, at: 64) == Self.document.origin?.digest, "the link")
        #expect(Array(bytes[96..<102]) == [12, 0, 0, 0, 0xd0, 0x9f], "the title's length and first letter")
        #expect(Array(bytes[112..<120]) == [0xfb] + [UInt8](repeating: 0xff, count: 7), "minus five")
    }

    @Test func anOlderVersionIsReadAndANewerOneRefused() throws {
        let older = try ObjectContents(encoding: FirstDocument(title: "old"))
        #expect(try older.decoded(as: SampleDocument.self) == SampleDocument(title: "old"))

        let newer = try ObjectContents(encoding: NextDocument())
        #expect(throws: ObjectError.unsupportedVersion) { try newer.decoded(as: SampleDocument.self) }
    }

    @Test func anObjectOfAnotherTypeIsRefused() throws {
        let contents = try ObjectContents(encoding: Self.document)

        #expect(throws: ObjectError.wrongSchema) { try contents.decoded(as: StoreRoot.self) }
    }

    /// Reading what a disk gave never traps, whatever it gave, and a changed object has another
    /// digest.
    @Test func everyChangedByteChangesTheDigestAndNeverTraps() throws {
        let bytes = try Self.bytes(of: Self.document)
        let digest = SHA256.digest(of: bytes.span)

        for index in bytes.indices {
            for change: UInt8 in [0x01, 0x80, 0xff] {
                var changed = bytes
                changed[index] ^= change
                _ = try? ObjectContents(in: changed.span).decoded(as: SampleDocument.self)
                #expect(SHA256.digest(of: changed.span) != digest, "byte \(index) changed by \(change)")
            }
        }
    }

    @Test func everyShortenedObjectIsDamaged() throws {
        let bytes = try Self.bytes(of: Self.document)

        for count in 0..<bytes.count {
            #expect(throws: ObjectError.damaged, "\(count) bytes") {
                try ObjectContents(in: bytes.span.extracting(0..<count))
            }
        }
    }

    @Test func aPayloadWithBytesOrLinksLeftOverIsDamaged() throws {
        var encoder = ObjectEncoder()
        Self.document.encode(into: &encoder)

        // The value itself is whole each time: only the end tells.
        try Self.readWhole(payload: encoder.payload, links: encoder.links)
        #expect(throws: ObjectError.damaged) {
            try Self.readWhole(payload: encoder.payload + [0], links: encoder.links)
        }
        #expect(throws: ObjectError.damaged) {
            try Self.readWhole(payload: encoder.payload, links: encoder.links + encoder.links)
        }
    }

    @Test func aValueTooLargeForAnObjectIsRefused() throws {
        // What the header and the rest of the document take of the largest object.
        let others = try Self.bytes(of: SampleDocument(title: "")).count
        let largest = StoreGeometry.maximumObjectByteCount - others

        let contents = try ObjectContents(
            encoding: SampleDocument(title: "", body: [UInt8](repeating: 7, count: largest)))
        #expect(contents.header.blockCount == StoreGeometry.maximumObjectBlockCount)

        #expect(throws: ObjectError.tooLarge) {
            try ObjectContents(encoding: SampleDocument(title: "", body: [UInt8](repeating: 7, count: largest + 1)))
        }
    }

    @Test func aDirectoryKeepsItsNamesInOrderEachOnce() throws {
        let digests = (0..<4).map { SHA256.digest(of: [UInt8($0)].span) }
        var directory = Directory()
        directory["b"] = digests[0]
        directory["c"] = digests[1]
        directory["a"] = digests[2]
        directory["b"] = digests[3]
        directory["c"] = nil
        directory["d"] = nil

        #expect(directory.entries.map(\.name) == ["a", "b"])
        #expect(directory["a"] == digests[2])
        #expect(directory["b"] == digests[3])
        #expect(directory["c"] == nil)

        let root = StoreRoot(collections: directory)
        #expect(try ObjectContents(encoding: root).decoded(as: StoreRoot.self) == root)
    }

    @Test func aDirectoryOutOfOrderOrWithANameTwiceIsDamaged() {
        let digest = SHA256.digest(of: [1].span)

        for names: [StoreName] in [["b", "a"], ["a", "a"]] {
            var encoder = ObjectEncoder()

            for name in names {
                encoder.write(name)
                encoder.write(link: digest)
            }

            #expect(throws: ObjectError.damaged) {
                var decoder = ObjectDecoder(payload: encoder.payload, links: encoder.links)
                _ = try StoreRoot(from: &decoder, version: 1)
            }
        }
    }

    @Test func aCollectionHasAtMostAsManyEntriesAsAnObjectHasLinks() throws {
        var entries = Directory()

        for index in 0..<Directory.maximumEntryCount {
            entries[try #require(StoreName("entry \(index)"))] = SHA256.digest(of: [1].span)
        }

        let full = StoreCollection(revision: 1, previous: nil, entries: entries)
        #expect(try ObjectContents(encoding: full).decoded(as: StoreCollection.self) == full)

        entries["one more"] = SHA256.digest(of: [1].span)
        #expect(throws: ObjectError.tooManyLinks) {
            try ObjectContents(encoding: StoreCollection(revision: 1, previous: nil, entries: entries))
        }
    }

    @Test func aCollectionWithNoRevisionOrNoneAfterItIsDamaged() throws {
        for revision in [0, UInt64.max] {
            let contents = try ObjectContents(
                encoding: StoreCollection(revision: revision, previous: nil, entries: Directory()))
            #expect(throws: ObjectError.damaged) { try contents.decoded(as: StoreCollection.self) }
        }
    }
}
