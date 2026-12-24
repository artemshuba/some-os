import Foundation
import SiteFormat
import Testing

@testable import StoreFormat

extension StoreImages {
    /// The folder of the site's publications, `1.publication` and `2.publication`, which the environment names; nil
    /// when nobody asked for a store of them.
    fileprivate static var publications: URL? {
        ProcessInfo.processInfo.environment["SOMEOS_SITE_PUBLICATIONS"].map {
            URL(filePath: $0, directoryHint: .isDirectory)
        }
    }
}

/// Writes stores with published sites to disk images, for the web server to serve (`make test-site-publication`),
/// and an empty one for the publisher (`make test-site-publisher`).
/// The publications are those the host's tools wrote.
@Suite(.enabled(if: StoreImages.directory != nil && StoreImages.publications != nil))
struct SiteImageTests {
    /// Room for two revisions of a file of 3 MiB, with both copies of each piece.
    private static let blockCount = 4096

    /// Blocks for several revisions of such a file, which the publisher in the guest commits.
    private static let vacantBlockCount = 16_384

    /// Where nothing was published yet.
    @Test func aStoreWithRoomForSites() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.vacantBlockCount)
        _ = try await disk.openEngine()
        try StoreImages.write(disk, as: "vacant", StoreChronicle())
    }

    @Test func aSiteOfTwoRevisions() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        let first = try await publish(1, over: nil, in: &engine)
        let second = try await publish(2, over: first, in: &engine)
        #expect(second.files.contains { $0.isCarried })
        try StoreImages.write(disk, as: "site", StoreChronicle())
    }

    /// The newest revision has an object of another type where the manifest belongs.
    @Test func aSiteWithoutItsManifest() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        _ = try await publish(1, over: nil, in: &engine)
        _ = try await engine.commit(
            SampleDocument(title: "no site"), as: SiteManifest.entryName, of: SiteManifest.collection)
        try StoreImages.write(disk, as: "no-manifest", StoreChronicle())
    }

    /// The schema and the store object are intact, but a site without any files has no index.
    @Test func aManifestWithoutAnIndex() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        var encoder = ObjectEncoder()
        encoder.write([UInt8](repeating: 0, count: Digest.byteCount))
        encoder.write(UInt32(0))
        let contents = try ObjectContents(schema: SiteManifest.schema, links: [], payload: encoder.payload)
        try await replaceManifest(with: contents, in: &engine)
        try StoreImages.write(disk, as: "no-index", StoreChronicle())
    }

    /// The entry exists, but the manifest describes only a prefix of the index.
    @Test func aManifestWithAShortLength() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        let first = try await publish(1, over: nil, in: &engine)
        let index = try #require(first.file(at: Array("/".utf8)))
        let short = SiteFile(
            path: index.path, type: index.type, byteCount: index.byteCount - 1, digest: index.digest)
        let list = try PublishedList([short], digest: first.publication)
        let contents = try ObjectContents(encoding: SiteManifest(publishing: list, after: nil))
        try await replaceManifest(with: contents, in: &engine)
        try StoreImages.write(disk, as: "short-index", StoreChronicle())
    }

    /// Changes only the manifest, preserving any existing file entries.
    private func replaceManifest(
        with contents: ObjectContents, in engine: inout StoreEngine<SimulatedMedium>
    ) async throws {
        let object = try ClientObject(StoreEngine<SimulatedMedium>.buffer(of: contents))
        let link = try await engine.put(object, knowing: KnownObjects(limit: 0)).link
        let entry = EntryRow(name: SiteManifest.entryName, value: link)
        let entries = try await engine.head(of: SiteManifest.collection)?.entries
        _ = try await engine.commit([.put(entry)], onto: entries, of: SiteManifest.collection)
    }

    /// Commits the publication `number` as the next revision, after `base`, and returns its manifest.
    private func publish(
        _ number: Int, over base: SiteManifest?, in engine: inout StoreEngine<SimulatedMedium>
    ) async throws -> SiteManifest {
        let folder = try #require(StoreImages.publications)
        let request = Array(try Data(contentsOf: folder.appending(path: "\(number).publication")))
        var parser = PublicationParser()
        var position = 0
        var manifest: SiteManifest?
        var edits = EntryEdits(limit: 64)
        var draft = LargeDraft(of: .empty)

        while true {
            switch parser.next(in: request.span, from: &position) {
            case .request(.publish(let list, expecting: _)):
                manifest = SiteManifest(publishing: list, after: base)

            case .content(let range, file: _, let offset):
                draft = try await engine.write(Array(request[range]), at: offset, to: draft)

            case .fileEnded(let index):
                let file = try #require(manifest?.files[index])
                #expect(edits.set(file.contentName, to: .draft(draft)) == true)
                draft = LargeDraft(of: .empty)

            case .needsMore:
                #expect(parser.end() == nil)
                let manifest = try #require(manifest)
                let object = try ClientObject(try StoreEngine.buffer(of: manifest))
                let link = try await engine.put(object, knowing: KnownObjects(limit: 0)).link
                #expect(edits.set(SiteManifest.entryName, to: link) == true)
                let entries = try await engine.head(of: SiteManifest.collection)?.entries
                _ = try await engine.commit(edits, onto: entries, of: SiteManifest.collection)
                return manifest

            case .request, .refused:
                Issue.record("publication \(number) is none")
                return try #require(manifest)
            }
        }
    }
}
