import Support
import Testing

/// The record a box's program starts with: where it lies, what it points at and what does not fit.
struct BoxArgumentsTests {
    private static let base = BoxArguments.record.lowerBound.rawValue
    private static let stringsStart = base + 80

    private func record(_ words: [String]) throws -> [UInt8] {
        let arguments = try #require(BoxArguments(words.map { Array($0.utf8) }))
        return (0..<arguments.byteCount).map(arguments.byte(at:))
    }

    /// The little-endian pointer `index` of `record`.
    private func pointer(_ index: Int, of record: [UInt8]) -> UInt64 {
        (0..<8).reduce(0) { $0 | UInt64(record[index * 8 + $1]) << UInt64($1 * 8) }
    }

    @Test func theRecordEndsTheStackAndKeepsItAligned() {
        #expect(BoxArguments.recordByteCount == 176)
        #expect(BoxArguments.record.upperBound == BoxLayout.stack.upperBound)
        #expect(BoxLayout.stack.contains(BoxArguments.record.lowerBound))
        #expect(Self.base % 16 == 0)
    }

    @Test func eachPointerNamesItsWordAndANullEndsTheList() throws {
        let record = try record(["greet", "", "Ada Lovelace"])

        #expect(record.count == 176)
        #expect(pointer(0, of: record) == Self.stringsStart)
        #expect(pointer(1, of: record) == Self.stringsStart + 6)
        #expect(pointer(2, of: record) == Self.stringsStart + 7)
        #expect((3..<10).allSatisfy { pointer($0, of: record) == 0 })

        let strings = Array("greet\0\0Ada Lovelace\0".utf8)
        #expect(Array(record[80..<80 + strings.count]) == strings)
        #expect(record[(80 + strings.count)...].allSatisfy { $0 == 0 })
    }

    @Test func nineWordsAreTheMost() throws {
        let nine = try record(Array(repeating: "w", count: 9))

        #expect(pointer(8, of: nine) == Self.stringsStart + 16)
        #expect(pointer(9, of: nine) == 0)
        #expect(BoxArguments(Array(repeating: [0x77], count: 10)) == nil)
    }

    @Test func theStringsFitExactlyOrNotAtAll() {
        let word = [UInt8](repeating: 0x78, count: 95)

        #expect(BoxArguments([word])?.byte(at: 174) == 0x78)
        #expect(BoxArguments([word])?.byte(at: 175) == 0)
        #expect(BoxArguments([word + [0x78]]) == nil)
        #expect(BoxArguments([word, []]) == nil)
        #expect(BoxArguments([Array(word.dropLast()), []]) != nil)
    }

    @Test func aWordWithANulIsRefused() {
        #expect(BoxArguments([[0x61, 0, 0x62]]) == nil)
    }

    @Test func noWordsAreAnEmptyList() throws {
        #expect(try record([]).allSatisfy { $0 == 0 })
        #expect(BoxArguments([])?.count == 0)
    }
}
