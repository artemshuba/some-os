import Support
import Testing

/// The blobs the device tree reader refuses: each built to break one rule of the format, and
/// refused with the error that names it, before anything is read from the tree.
struct DeviceTreeRefusalTests {
    private typealias Blob = DeviceTreeBlobBuilder.Blob
    private typealias Tree = DeviceTree<Blob>

    // MARK: - Header

    @Test func aSourceShorterThanTheHeaderIsRefused() {
        let byteCount = DeviceTreeBlobBuilder.headerByteCount - 1
        let blob = Blob(bytes: Array(DeviceTreeBlobBuilder.tree().bytes.prefix(byteCount)))

        #expect(throws: DeviceTreeError.truncatedHeader(byteCount: byteCount)) { try Tree(blob) }
    }

    @Test func aBlobWithAnotherMagicNumberIsRefused() {
        var blob = DeviceTreeBlobBuilder.tree()
        blob.setHeader(.magic, to: 0xfeed_d00d)

        #expect(throws: DeviceTreeError.wrongMagic(found: 0xfeed_d00d)) { try Tree(blob) }
    }

    @Test func aBlobNotCompatibleWithVersion17IsRefused() {
        var blob = DeviceTreeBlobBuilder.tree()
        blob.setHeader(.lastCompatibleVersion, to: 18)

        #expect(throws: DeviceTreeError.unsupportedVersion(lastCompatibleVersion: 18)) { try Tree(blob) }
    }

    @Test func aBlobLargerThanItsSourceIsRefused() {
        var blob = DeviceTreeBlobBuilder.tree()
        let available = blob.byteCount
        blob.setHeader(.totalSize, to: UInt32(available + 1))

        let expected = DeviceTreeError.sizeBeyondSource(totalByteCount: available + 1, availableByteCount: available)
        #expect(throws: expected) { try Tree(blob) }
    }

    // MARK: - Blocks

    @Test func aStructureBlockPastTheBlobsEndIsRefused() {
        var blob = DeviceTreeBlobBuilder.tree()
        blob.setHeader(.structureByteCount, to: blob.header(.structureByteCount) + blob.header(.totalSize))

        #expect(throws: DeviceTreeError.blockOutsideBlob) { try Tree(blob) }
    }

    @Test func aStructureBlockStartingOffTheFourByteGridIsRefused() {
        // The block starts two bytes later and ends where it did, inside the blob.
        var blob = Self.treeWithAProperty()
        blob.setHeader(.structureOffset, to: blob.header(.structureOffset) + 2)
        blob.setHeader(.structureByteCount, to: blob.header(.structureByteCount) - 2)

        #expect(throws: DeviceTreeError.blockOutsideBlob) { try Tree(blob) }
    }

    @Test func aStructureBlockEndingOffTheFourByteGridIsRefused() {
        var blob = Self.treeWithAProperty()
        blob.setHeader(.structureByteCount, to: blob.header(.structureByteCount) - 2)

        #expect(throws: DeviceTreeError.blockOutsideBlob) { try Tree(blob) }
    }

    @Test func aStringsBlockInsideTheHeaderIsRefused() {
        var blob = DeviceTreeBlobBuilder.tree()
        blob.setHeader(.stringsOffset, to: UInt32(DeviceTreeBlobBuilder.HeaderField.structureOffset.rawValue))

        #expect(throws: DeviceTreeError.blockOutsideBlob) { try Tree(blob) }
    }

    @Test func aStringsBlockPastTheBlobsEndIsRefused() {
        var blob = Self.treeWithAProperty()
        blob.setHeader(.stringsByteCount, to: blob.header(.stringsByteCount) + 1)

        #expect(throws: DeviceTreeError.blockOutsideBlob) { try Tree(blob) }
    }

    // MARK: - Tokens

    @Test func anUnknownTokenIsRefusedAtItsOffset() {
        var builder = DeviceTreeBlobBuilder()
        builder.beginNode("")
        let offset = builder.nextTokenOffset
        let tokenBetweenNoOperationAndEnd: UInt32 = 5
        builder.word(tokenBetweenNoOperationAndEnd)
        builder.token(.endNode)
        builder.token(.end)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aNodeNameThatRunsOutOfTheStructureBlockIsRefused() {
        // The strings block after the structure block holds a NUL the name must not reach.
        var builder = DeviceTreeBlobBuilder()
        builder.beginNode("")
        builder.property("model", strings: "board")
        let offset = builder.nextTokenOffset
        builder.token(.beginNode)
        builder.bytes(Array("uart".utf8))

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aPropertyTokenAsTheLastWordOfTheBlobIsRefused() {
        var builder = DeviceTreeBlobBuilder()
        builder.beginNode("")
        let offset = builder.nextTokenOffset
        builder.token(.property)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aPropertyValueThatRunsOutOfTheStructureBlockIsRefused() {
        var builder = DeviceTreeBlobBuilder()
        builder.beginNode("")
        builder.property("model", strings: "board")
        let offset = builder.nextTokenOffset
        let lengthPastTheBlock: UInt32 = 64
        builder.token(.property)
        builder.word(lengthPastTheBlock)
        builder.word(0)
        builder.token(.endNode)
        builder.token(.end)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aPropertyNamedOutsideTheStringsBlockIsRefused() {
        var builder = DeviceTreeBlobBuilder()
        builder.beginNode("")
        let offset = builder.nextTokenOffset
        let offsetPastTheStringsBlock: UInt32 = 64
        builder.property(nameOffset: offsetPastTheStringsBlock, value: [])
        builder.token(.endNode)
        builder.token(.end)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aPropertyWhoseNameHasNoNULIsRefused() {
        // The strings block, and the blob, end with the name's last letter.
        var builder = DeviceTreeBlobBuilder()
        builder.beginNode("")
        let offset = builder.nextTokenOffset
        builder.property(nameOffset: builder.unterminatedName("model"), value: [])
        builder.token(.endNode)
        builder.token(.end)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    // MARK: - Tree

    @Test func aPropertyOutsideEveryNodeIsRefused() {
        var builder = DeviceTreeBlobBuilder()
        let offset = builder.nextTokenOffset
        builder.property("model", strings: "board")
        builder.node("")
        builder.token(.end)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aPropertyAfterAChildIsRefused() {
        // Read as written, the node would look enabled: its status comes after its child.
        var builder = DeviceTreeBlobBuilder()
        builder.beginNode("")
        builder.beginNode("uart")
        builder.node("port")
        let offset = builder.nextTokenOffset
        builder.property("status", strings: "disabled")
        builder.token(.endNode)
        builder.token(.endNode)
        builder.token(.end)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aNodeLeftOpenIsRefusedAtTheEndToken() {
        var builder = DeviceTreeBlobBuilder()
        builder.beginNode("")
        builder.node("cpus")
        let offset = builder.nextTokenOffset
        builder.token(.end)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aNodeClosedTwiceIsRefused() {
        var builder = DeviceTreeBlobBuilder()
        builder.node("")
        let offset = builder.nextTokenOffset
        builder.token(.endNode)
        builder.token(.end)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aSecondRootIsRefused() {
        var builder = DeviceTreeBlobBuilder()
        builder.node("")
        let offset = builder.nextTokenOffset
        builder.node("")
        builder.token(.end)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aStructureBlockOfOnlyTheEndTokenIsRefused() {
        var builder = DeviceTreeBlobBuilder()
        let offset = builder.nextTokenOffset
        builder.token(.end)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aStructureBlockWithoutItsEndTokenIsRefusedAtItsEnd() {
        var builder = DeviceTreeBlobBuilder()
        builder.node("")
        let offset = builder.nextTokenOffset

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func aNodeNestedSeventeenDeepIsRefused() {
        let blob = DeviceTreeBlobBuilder.nested(depth: 17)

        #expect(throws: DeviceTreeError.nestingTooDeep) { try Tree(blob) }
    }

    // MARK: - Helpers

    /// A valid tree whose root has one property, so its strings block is not empty.
    private static func treeWithAProperty() -> Blob {
        DeviceTreeBlobBuilder.tree { $0.property("model", strings: "board") }
    }
}
