import Testing

@testable import StoreFormat

/// A disk with one long chain of objects, each linking to the one before it, whose bytes are made as they
/// are read: a hundred thousand blocks need not be in memory for that.
struct ChainMedium: StoreMedium {
    /// The store's blocks.
    let blockCount: Int

    /// The objects, each after the one it links to, in blocks one after another.
    private let objects: [StoredLink]

    /// The end of the chain, from which everything in it is reached.
    var last: StoredLink { objects[objects.count - 1] }

    /// A chain of `count` objects in a store of `layout`, the first one first in the pool, or last when
    /// `isBackwards` is true.
    init(of count: Int, in layout: StoreLayout, isBackwards: Bool) throws {
        blockCount = layout.blockCount
        var objects: [StoredLink] = []

        for index in 0..<count {
            let block = layout.pool.lowerBound + (isBackwards ? count - 1 - index : index)
            let contents = try Self.contents(linkingTo: objects.last)
            var bytes = SimulatedBlocks.blank
            var span = bytes.mutableSpan
            contents.store(into: &span)
            objects.append(
                StoredLink(
                    digest: SHA256.digest(of: span.span.extracting(0..<contents.header.objectByteCount)),
                    places: LocationPair(primary: Locator(block: block, blockCount: 1, hasLinks: index > 0))))
        }

        self.objects = objects
    }

    /// An object that links to `link` alone, if it is not nil.
    private static func contents(linkingTo link: StoredLink?) throws(ObjectError) -> ObjectContents {
        try ObjectContents(schema: SampleDocument.schema, links: link.map { [$0.digest] } ?? [], payload: [])
    }

    func makeBuffer(blockCount: Int) throws(StoreFailure) -> SimulatedMedium.Buffer {
        SimulatedMedium.Buffer(bytes: [UInt8](repeating: 0, count: blockCount * StoreGeometry.blockByteCount))
    }

    func read(
        _ block: Int,
        into buffer: consuming SimulatedMedium.Buffer
    ) async throws(StoreFailure) -> SimulatedMedium.Buffer {
        let first = objects[0].places.primary.block
        let index = abs(block - first)
        let before = index > 0 ? objects[index - 1] : nil
        var buffer = buffer

        do {
            let contents = try Self.contents(linkingTo: before)

            buffer.withMutableBytes { bytes in
                contents.store(into: &bytes)
                ObjectSeal.store(
                    objects[index].places, links: before.map { [$0.places] } ?? [], after: contents.header, into: &bytes
                )
            }
        } catch {
            throw .refused(error)
        }

        return buffer
    }

    func write(
        _ buffer: consuming SimulatedMedium.Buffer,
        at block: Int
    ) async throws(StoreFailure) -> SimulatedMedium.Buffer {
        throw .medium
    }

    func flush() async throws(StoreFailure) {
        throw .medium
    }
}
