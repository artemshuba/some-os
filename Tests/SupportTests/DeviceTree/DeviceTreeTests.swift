import Foundation
import Support
import Testing

/// The device tree reader: QEMU's own blob read as the kernel will read it, and small built blobs
/// that each break one rule of the format.
struct DeviceTreeTests {
    private typealias Blob = DeviceTreeBlobBuilder.Blob
    private typealias Tree = DeviceTree<Blob>
    private typealias Node = Tree.Node

    /// A sink that keeps every byte, to read a ``DeviceTree/Text`` as a string.
    private struct Recorder: ByteSink {
        var bytes: [UInt8] = []

        mutating func write(_ byte: UInt8) {
            bytes.append(byte)
        }
    }

    // MARK: - QEMU's tree

    @Test func qemusBlobIsReadWithTheSizeItsHeaderGives() throws {
        let tree = try Self.qemuTree()

        #expect(tree.byteCount == 7785, "the size of the blob dtc wrote, from its header")
    }

    @Test func qemusRootHasFortyNineChildren() throws {
        let root = try Self.qemuTree().root

        #expect(Self.string(root.name) == "", "the root's name is empty")
        #expect(Self.childCount(of: root) == 49, "QEMU 11.1.4 describes 49 nodes under the root")
    }

    @Test func qemusFirmwareIsCalledWithTheHypervisorCall() throws {
        let psci = try #require(Self.child(of: Self.qemuTree().root, named: "psci"))

        #expect(psci.isCompatible(with: "arm,psci-1.0"), "QEMU's firmware implements PSCI 1.0")
        #expect(psci.isCompatible(with: "arm,psci-0.2"), "and lists 0.2 after it")
        #expect(psci.property("method")?.containsString("hvc") == true, "the conduit is hvc")
        #expect(psci.property("method")?.containsString("smc") == false, "and not smc")
    }

    @Test func qemusMemoryIs128MiBAtTheStartOfRAM() throws {
        let tree = try Self.qemuTree()
        let memoryNode = try #require(Self.child(of: tree.root, named: "memory@40000000"))

        let block = try #require(memoryNode.registerBlock(0))

        #expect(block.start == 0x4000_0000, "RAM starts at 1 GiB")
        #expect(block.byteCount == 0x800_0000, "-m 128M gives 128 MiB")
        #expect(tree.memory == PhysicalAddress(0x4000_0000)..<PhysicalAddress(0x4800_0000), "the same stretch")
    }

    @Test func qemusSerialPortIsAPL011WithOnePageOfRegisters() throws {
        let serial = try #require(Self.child(of: Self.qemuTree().root, named: "pl011@9000000"))

        let block = try #require(serial.registerBlock(0))

        #expect(serial.isCompatible(with: "arm,pl011"), "matched by its compatible string")
        #expect(serial.isEnabled, "it has no status, so it may be used")
        #expect(block.start == 0x900_0000 && block.byteCount == 0x1000, "4 KiB of registers at its unit address")
        #expect(serial.registerBlock(1) == nil, "it has one register block")
        #expect(Self.string(serial.name) == "pl011@9000000", "the name is written with its unit address")
    }

    @Test func qemusInterruptControllerHasTwoRegisterBlocks() throws {
        let controller = try #require(Self.child(of: Self.qemuTree().root, named: "intc@8000000"))

        let distributor = try #require(controller.registerBlock(0))
        let cpuInterface = try #require(controller.registerBlock(1))

        #expect(controller.isCompatible(with: "arm,cortex-a15-gic"), "QEMU's GICv2")
        #expect(distributor.start == 0x800_0000 && distributor.byteCount == 0x1_0000, "the distributor")
        #expect(cpuInterface.start == 0x801_0000 && cpuInterface.byteCount == 0x1_0000, "the CPU interface")
        #expect(controller.registerBlock(2) == nil, "there is no third block")
    }

    @Test func qemusTimersThirdInterruptIsPrivateInterrupt11() throws {
        let timer = try #require(Self.child(of: Self.qemuTree().root, named: "timer"))
        let interrupts = try #require(timer.property("interrupts"))

        #expect(timer.isCompatible(with: "arm,armv8-timer"), "the architected timer")
        #expect(interrupts.cellCount == 12, "four interrupts of three cells")
        #expect(interrupts.cell(6) == 1, "entry 2 is a private peripheral interrupt")
        #expect(interrupts.cell(7) == 11, "number 11")
        #expect(interrupts.cell(8) == 0x104, "level-triggered, high, on CPU 0")
        #expect(interrupts.cell(12) == nil, "there is no thirteenth cell")
    }

    // MARK: - Refused blobs

    @Test func aSourceShorterThanTheHeaderIsRefused() {
        let blob = Blob(bytes: Array(DeviceTreeBlobBuilder.tree().bytes.prefix(39)))

        #expect(throws: DeviceTreeError.truncatedHeader(byteCount: 39)) { try Tree(blob) }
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

    @Test func aStructureBlockPastTheBlobsEndIsRefused() {
        var blob = DeviceTreeBlobBuilder.tree()
        blob.setHeader(.structureByteCount, to: blob.header(.structureByteCount) + blob.header(.totalSize))

        #expect(throws: DeviceTreeError.blockOutsideBlob) { try Tree(blob) }
    }

    @Test func aStructureBlockOffTheFourByteGridIsRefused() {
        var blob = DeviceTreeBlobBuilder.tree()
        blob.setHeader(.structureOffset, to: blob.header(.structureOffset) + 2)

        #expect(throws: DeviceTreeError.blockOutsideBlob) { try Tree(blob) }
    }

    @Test func aStringsBlockInsideTheHeaderIsRefused() {
        var blob = DeviceTreeBlobBuilder.tree()
        blob.setHeader(.stringsOffset, to: UInt32(DeviceTreeBlobBuilder.HeaderField.structureOffset.rawValue))

        #expect(throws: DeviceTreeError.blockOutsideBlob) { try Tree(blob) }
    }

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

    @Test func aPropertyOutsideEveryNodeIsRefused() {
        var builder = DeviceTreeBlobBuilder()
        let offset = builder.nextTokenOffset
        builder.property("model", strings: "board")
        builder.node("")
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

    @Test func aSecondRootIsRefused() {
        var builder = DeviceTreeBlobBuilder()
        builder.node("")
        let offset = builder.nextTokenOffset
        builder.node("")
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
        let blob = Self.nested(depth: 17)

        #expect(throws: DeviceTreeError.nestingTooDeep) { try Tree(blob) }
    }

    // MARK: - Built trees

    @Test func aNodeNestedSixteenDeepIsRead() throws {
        var node = try Tree(Self.nested(depth: 16)).root

        for _ in 1..<16 {
            var children = node.children
            let child = children.next()
            node = try #require(child, "every level below the root has a child")
        }

        #expect(Self.childCount(of: node) == 0, "the sixteenth level has no children")
    }

    @Test func onlyAMissingStatusOrTheStatusOkayEnables() throws {
        let unmarked = try Self.onlyChild(in: DeviceTreeBlobBuilder.tree { $0.node("uart") })
        let okay = try Self.onlyChild(in: Self.tree(status: "okay"))
        let disabled = try Self.onlyChild(in: Self.tree(status: "disabled"))
        let shortened = try Self.onlyChild(in: Self.tree(status: "ok"))

        #expect(unmarked.isEnabled, "no status means okay")
        #expect(okay.isEnabled, "\"okay\" marks a usable device")
        #expect(!disabled.isEnabled, "\"disabled\" marks a device that may not be used")
        #expect(!shortened.isEnabled, "the specification's value is \"okay\", not \"ok\"")
    }

    @Test func aParentWithoutCellCountsGivesTwoAddressCellsAndOneSizeCell() throws {
        let node = try Self.onlyChild(
            in: DeviceTreeBlobBuilder.tree {
                $0.node("uart@100002000") { $0.property("reg", cells: 0x1, 0x2000, 0x100) }
            }
        )

        let block = try #require(node.registerBlock(0))

        #expect(block.start == 0x1_0000_2000, "two cells make the address")
        #expect(block.byteCount == 0x100, "one cell makes the size")
    }

    @Test func aRegisterEntryWiderThan64BitsReadsAsNil() throws {
        let blob = DeviceTreeBlobBuilder.tree {
            $0.property("#address-cells", cells: 3)
            $0.property("#size-cells", cells: 1)
            $0.node("device@0") { $0.property("reg", cells: 0, 0, 0x1000, 0x100) }
        }

        let node = try Self.onlyChild(in: blob)

        #expect(node.registerBlock(0) == nil, "a three-cell address does not fit a UInt64")
    }

    @Test func aParentWithNoSizeCellsGivesEntriesOfSizeZero() throws {
        let blob = DeviceTreeBlobBuilder.tree {
            $0.property("#address-cells", cells: 1)
            $0.property("#size-cells", cells: 0)
            $0.node("cpu@1") { $0.property("reg", cells: 1) }
        }

        let block = try #require(Self.onlyChild(in: blob).registerBlock(0))

        #expect(block.start == 1 && block.byteCount == 0, "an address and no size")
    }

    @Test func aPropertyWithNoValueHasNoCellsAndNoStrings() throws {
        let node = try Self.onlyChild(
            in: DeviceTreeBlobBuilder.tree { $0.node("bus") { $0.property("dma-coherent", value: []) } })

        let property = try #require(node.property("dma-coherent"), "the property is present")

        #expect(property.byteCount == 0 && property.cellCount == 0, "its value is empty")
        #expect(property.cell(0) == nil, "there is no first cell")
        #expect(!property.containsString(""), "an empty value holds no string, not even an empty one")
    }

    @Test func aStringListMatchesWholeEntriesOnly() throws {
        let node = try Self.onlyChild(
            in: DeviceTreeBlobBuilder.tree {
                $0.node("uart") { $0.property("compatible", strings: "vendor,uart2", "vendor,uart") }
            }
        )

        #expect(node.isCompatible(with: "vendor,uart2"), "the first entry")
        #expect(node.isCompatible(with: "vendor,uart"), "the second entry")
        #expect(!node.isCompatible(with: "vendor"), "a prefix of an entry is not an entry")
        #expect(!node.isCompatible(with: "vendor,uart23"), "nor is a longer string")
        #expect(node.property("model") == nil, "a property the node lacks is nil")
    }

    @Test func noOperationTokensAreSkippedEverywhere() throws {
        var builder = DeviceTreeBlobBuilder()
        builder.token(.noOperation)
        builder.node("") {
            $0.token(.noOperation)
            $0.property("model", strings: "board")
            $0.token(.noOperation)
            $0.node("first")
            $0.token(.noOperation)
            $0.node("second")
        }
        builder.token(.end)

        let root = try Tree(builder.build()).root

        #expect(root.property("model")?.containsString("board") == true, "the property after a no-op is found")
        #expect(Self.childCount(of: root) == 2, "both children are found")
    }

    @Test func aTreeWithoutAMemoryNodeDescribesNoMemory() throws {
        let tree = try Tree(DeviceTreeBlobBuilder.tree { $0.node("uart") })

        #expect(tree.memory == nil, "the caller learns that memory is not described")
    }

    // MARK: - Helpers

    /// The tree of QEMU 11.1.4's `virt` machine with the boot tests' flags, from the fixture.
    private static func qemuTree() throws -> Tree {
        let url = try #require(
            Bundle.module.url(forResource: "qemu-virt", withExtension: "dtb", subdirectory: "Fixtures"))
        return try Tree(Blob(bytes: [UInt8](Data(contentsOf: url))))
    }

    /// The first child of `node` called `name`, or nil when it has none.
    private static func child(of node: Node, named name: StaticString) -> Node? {
        var children = node.children
        while let child = children.next() {
            if child.name == name {
                return child
            }
        }

        return nil
    }

    /// The only child of the root of `blob`.
    private static func onlyChild(in blob: Blob) throws -> Node {
        var children = try Tree(blob).root.children
        let first = children.next()
        let child = try #require(first, "the root has a child")
        #expect(children.next() == nil, "the root has one child")

        return child
    }

    /// How many children `node` has.
    private static func childCount(of node: Node) -> Int {
        var children = node.children
        var count = 0
        while children.next() != nil {
            count += 1
        }

        return count
    }

    /// The bytes of `text` as a string.
    private static func string(_ text: Tree.Text) -> String {
        var recorder = Recorder()
        text.write(to: &recorder)

        return String(decoding: recorder.bytes, as: UTF8.self)
    }

    /// A tree of `depth` levels, the root counted, each with one child but the last.
    private static func nested(depth: Int) -> Blob {
        var builder = DeviceTreeBlobBuilder()
        builder.beginNode("")
        for _ in 1..<depth {
            builder.beginNode("n")
        }

        for _ in 0..<depth {
            builder.token(.endNode)
        }

        builder.token(.end)

        return builder.build()
    }

    /// A tree whose root has one child with the `status` given.
    private static func tree(status: String) -> Blob {
        DeviceTreeBlobBuilder.tree { $0.node("uart") { $0.property("status", strings: status) } }
    }
}
