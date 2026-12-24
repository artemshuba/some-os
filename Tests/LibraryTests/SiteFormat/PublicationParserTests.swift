import Foundation
import SiteFormat
import StoreFormat
import Testing

struct PublicationParserTests {
    /// The requests of the fixture by name.
    private static func pinned() throws -> [String: [UInt8]] {
        let url = try #require(
            Bundle.module.url(forResource: "publication", withExtension: "txt", subdirectory: "Fixtures"))
        var requests: [String: [UInt8]] = [:]

        for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: " ")
            let digits = Array(parts[1])
            requests[String(parts[0])] = try stride(from: 0, to: digits.count, by: 2).map { index in
                try #require(UInt8(String(digits[index...index + 1]), radix: 16))
            }
        }

        return requests
    }

    private func refusal(_ bytes: [UInt8]) -> PublicationRefusal? {
        ParsedPublication(bytes).refusal
    }

    // MARK: - Whole requests

    @Test func theBytesTheHostWritesAreRead() throws {
        let pinned = try Self.pinned()
        let publication = ParsedPublication(try #require(pinned["publication"]))
        let files = SampleSite(SampleSite.small.files + [SampleSite.File("/empty")])

        #expect(publication.refusal == nil)
        #expect(publication.requests == [.publish(try files.list(), expecting: 7)])
        #expect(publication.contents == [0: Array("<p>one</p>".utf8), 1: Array("p{}".utf8)])
        #expect(publication.endedFiles == [0, 1, 2])

        #expect(ParsedPublication(try #require(pinned["rollback"])).requests == [.rollBack(to: 3, expecting: 9)])
        #expect(ParsedPublication(try #require(pinned["previous"])).requests == [.rollBack(to: nil, expecting: nil)])
        #expect(ParsedPublication(try #require(pinned["state"])).requests == [.state])
    }

    @Test func everySplitOfAPublicationGivesTheSameFiles() {
        let bytes = SampleSite.small.request
        let whole = ParsedPublication(bytes)
        #expect(whole.refusal == nil && whole.isInOrder)

        for cut in 0...bytes.count {
            #expect(ParsedPublication([bytes[..<cut], bytes[cut...]]) == whole)
        }

        #expect(ParsedPublication(bytes.indices.map { bytes[$0...$0] }) == whole)
    }

    // MARK: - Refusals

    @Test func aPublicationCutAnywhereIsNotWhole() {
        let bytes = SampleSite.small.request

        for count in 0..<bytes.count {
            #expect(refusal(Array(bytes[..<count])) == .cut)
        }
    }

    @Test func bytesAfterTheLastFileAreRefused() throws {
        #expect(refusal(SampleSite.small.request + [0]) == .trailingBytes)
        #expect(refusal(try #require(try Self.pinned()["state"]) + [0]) == .trailingBytes)
    }

    @Test func aRequestOfHTTPIsRefusedAtItsFirstByte() {
        var parser = PublicationParser()
        var position = 0
        #expect(parser.next(in: Array("P".utf8).span, from: &position) == .refused(.notAPublication))
        #expect(refusal(Array("SITEPUB2".utf8)) == .notAPublication)
    }

    @Test func aHeadThatGivesWhatItsActionDoesNotTakeIsRefused() {
        let site = SampleSite.small
        #expect(refusal(site.head(action: 0)) == .notAPublication)
        #expect(refusal(site.head(action: 1, target: 1)) == .notAPublication)
        #expect(refusal(site.head(action: 2)) == .notAPublication)
        #expect(refusal(site.head(action: 3)) == .notAPublication)
        #expect(refusal(site.head(action: 3, fileCount: 0, listByteCount: 0, target: 1)) == .notAPublication)
    }

    @Test func aFileWithOtherBytesThanItsDigestSaysIsRefused() {
        var bytes = SampleSite.small.request
        bytes[bytes.count - 1] ^= 1
        let parsed = ParsedPublication(bytes)
        #expect(parsed.refusal == .wrongContent(1))
        #expect(parsed.endedFiles == [0])
    }

    @Test func aListThatDoesNotEndWithItsLastFileIsRefused() {
        let site = SampleSite.small
        let list = site.listBytes
        #expect(refusal(site.head(fileCount: 3) + list) == .damagedList)
        #expect(refusal(site.head(fileCount: 1) + list) == .damagedList)
        #expect(refusal(site.head(listByteCount: list.count - 1) + list.dropLast()) == .damagedList)
    }

    @Test func aListTooLongIsRefusedBeforeItComes() {
        let site = SampleSite.small
        #expect(refusal(site.head(fileCount: 257)) == .list(.tooManyFiles))
        #expect(refusal(site.head(listByteCount: 32_001)) == .list(.tooLarge))
    }

    @Test func aSiteWithoutAnIndexIsRefusedBeforeItsFiles() {
        let parsed = ParsedPublication(SampleSite([SampleSite.File("/a", "text/plain", "a")]).request)
        #expect(parsed.refusal == .list(.noIndex))
        #expect(parsed.contents.isEmpty)
    }

    @Test func aRefusalStaysWhateverFollows() {
        var parser = PublicationParser()
        var position = 0
        _ = parser.next(in: Array("GET ".utf8).span, from: &position)
        position = 0
        #expect(parser.next(in: SampleSite.small.request.span, from: &position) == .refused(.notAPublication))
        #expect(parser.end() == .notAPublication)
    }
}
