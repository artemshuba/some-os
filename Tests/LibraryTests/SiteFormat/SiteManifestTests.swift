import SiteFormat
import Testing

@testable import StoreFormat

struct SiteManifestTests {
    private typealias File = SampleSite.File

    private static let index = File("/index.html", "text/html", "<p>one</p>")

    private func error(_ files: [File]) -> PublishedListError? {
        do throws(PublishedListError) {
            _ = try SampleSite([Self.index] + files).list()
            return nil
        } catch {
            return error
        }
    }

    private func manifest(_ files: [File], after base: SiteManifest? = nil) throws -> SiteManifest {
        SiteManifest(publishing: try SampleSite([Self.index] + files).list(), after: base)
    }

    // MARK: - Files

    @Test func onlyPathsARequestCanNameArePublished() {
        for path in ["", "/", "a", "a/b", "/a b", "/a?b", "/a#b", "/a%20b", "/a\r\nb", "/é"] {
            #expect(error([File(path)]) == .badPath(1), "\(path)")
        }

        #expect(error([File("/" + String(repeating: "a", count: 254))]) == nil)
        #expect(error([File("/" + String(repeating: "a", count: 255))]) == .badPath(1))
    }

    @Test func aTypeCannotAddAFieldToAResponse() {
        for type in ["", "text/html\r\nSet-Cookie: a", "text/html\n", "a\u{7F}", String(repeating: "a", count: 128)] {
            #expect(error([File("/a", type)]) == .badType(1))
        }

        #expect(error([File("/a", "text/html; charset=utf-8")]) == nil)
    }

    @Test func aPathIsPublishedOnce() {
        #expect(error([File("/a"), File("/b"), File("/a", "text/css", "p{}")]) == .repeatedPath(3))
        #expect(error([File("/a"), File("/A")]) == nil)
    }

    @Test func aVersionedPathStartsWithTheDigestOfItsFile() {
        let file = File(versioned: "/a.css", "text/css", "p{}")
        #expect(error([file]) == nil)
        #expect(error([File(file.path, "text/css", "q{}")]) == .wrongVersion(1))
        #expect(error([File("/v/a.css")]) == .wrongVersion(1))
        #expect(error([File(String(file.path.dropLast("a.css".count)), "text/css", "p{}")]) == .wrongVersion(1))
    }

    @Test func theFilesOfOnePublicationHaveALimit() {
        let limit = PublishedList.maximumFileCount
        #expect(error((1..<limit).map { File("/\($0)") }) == nil)
        #expect(error((1...limit).map { File("/\($0)") }) == .tooManyFiles)

        let long = String(repeating: "a", count: 240)
        #expect(error((1..<128).map { File("/\(long)\($0)") }) == .tooLarge)
    }

    @Test func equalBytesHaveOneEntryAndTheManifestAnother() {
        let one = File("/a", "text/plain", "same").listed
        let other = File("/b", "text/css", "same").listed
        #expect(one.contentName == other.contentName)
        #expect(one.contentName.text == "f." + one.digest.hexadecimal.prefix(28))
        #expect(one.contentName != Self.index.listed.contentName)
        #expect(one.contentName != SiteManifest.entryName)
    }

    // MARK: - Manifest

    @Test func aRequestFindsItsFileAndTheRootIsTheIndex() throws {
        let manifest = try manifest([File("/a")])
        #expect(manifest.file(at: Array("/".utf8)) == Self.index.listed)
        #expect(manifest.file(at: Array("/index.html".utf8)) == Self.index.listed)
        #expect(manifest.file(at: Array("/a".utf8)) == File("/a").listed)
        #expect(manifest.file(at: Array("/b".utf8)) == nil)
    }

    @Test func versionedFilesAreCarriedThroughOnePublication() throws {
        let old = File(versioned: "/a.css", "text/css", "old")
        let new = File(versioned: "/a.css", "text/css", "new")
        let kept = File(versioned: "/b.css", "text/css", "kept")

        let first = try manifest([old, kept, File("/plain")])
        let second = try manifest([new, kept], after: first)
        #expect(second.files.map(\.path) == [Self.index, new, kept, old].map { Array($0.path.utf8) })
        #expect(second.files.map(\.isCarried) == [false, false, false, true])

        let third = try manifest([new], after: second)
        #expect(third.file(at: Array(old.path.utf8)) == nil)
        #expect(third.file(at: Array(kept.path.utf8))?.isCarried == true)
    }

    @Test func aManifestIsReadAsItWasWritten() throws {
        let base = try manifest([File(versioned: "/a.css", "text/css", "old")])
        let manifest = try manifest([File(versioned: "/a.css", "text/css", "new")], after: base)
        #expect(try stored(manifest) == manifest)
    }

    @Test func theLargestPublicationHasRoomForAllItCarries() throws {
        let name = "/" + String(repeating: "n", count: 200)
        let files = { (text: String) in
            (1...100).map { File(versioned: "\(name)\($0)", "image/png", "\(text)\($0)") }
        }

        let manifest = try manifest(files("new"), after: try manifest(files("old")))
        #expect(manifest.files.count == 201)
        #expect(try stored(manifest) == manifest)
    }

    @Test func theStoredListMustAlsoDescribeASite() throws {
        let index = Self.index.listed
        let style = File(versioned: "/a.css", "text/css", "old").listed
        let carried = SiteFile(
            path: style.path, type: style.type, byteCount: style.byteCount, digest: style.digest, isCarried: true)
        let wrong = File(String(decoding: style.path, as: UTF8.self), "text/css", "new").listed

        #expect(throws: PublishedListError.misplacedCarry(1)) {
            try PublishedList([index, carried], digest: index.digest)
        }

        for files in [[], [style], [index, index], [index, wrong], [index, style, carried], [carried, index]] {
            let contents = try unchecked(files)
            #expect(throws: ObjectError.damaged) { try contents.decoded(as: SiteManifest.self) }
        }
    }

    /// Writes the stored representation directly so the publisher cannot reject it first.
    private func unchecked(_ files: [SiteFile]) throws -> ObjectContents {
        var encoder = ObjectEncoder()
        encoder.write([UInt8](repeating: 0, count: Digest.byteCount))
        encoder.write(UInt32(files.count))
        for file in files {
            encoder.write(file.path)
            encoder.write(file.type)
            encoder.write(file.byteCount)
            var digest = [UInt8](repeating: 0, count: Digest.byteCount)
            var bytes = digest.mutableSpan
            file.digest.store(into: &bytes, at: 0)
            encoder.write(digest)
            encoder.write(file.isCarried)
        }

        return try ObjectContents(schema: SiteManifest.schema, links: [], payload: encoder.payload)
    }

    /// `manifest` as a store gives it back.
    private func stored(_ manifest: SiteManifest) throws -> SiteManifest {
        let contents = try ObjectContents(encoding: manifest)
        var bytes = [UInt8](repeating: 0, count: contents.header.objectByteCount)
        var span = bytes.mutableSpan
        contents.store(into: &span)
        return try ObjectContents(in: bytes.span).decoded(as: SiteManifest.self)
    }
}
