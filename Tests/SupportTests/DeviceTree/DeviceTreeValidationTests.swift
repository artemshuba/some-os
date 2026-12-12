import Support
import Testing

/// A malformed description must never grant access to a device or supply an address.
struct DeviceTreeValidationTests {
    private typealias Builder = DeviceTreeBlobBuilder
    private typealias Tree = DeviceTree<Builder.Blob>

    @Test func aStatusListOrDuplicateCannotEnableADevice() throws {
        let list = try Tree(Builder.tree { $0.property("status", strings: "disabled", "okay") })
        let trailing = try Tree(Builder.tree { $0.property("status", strings: "okay", "") })
        let duplicate = try Tree(
            Builder.tree {
                $0.property("status", strings: "okay")
                $0.token(.noOperation)
                $0.property("status", strings: "disabled")
            }
        )

        #expect(!list.root.isEnabled)
        #expect(!trailing.root.isEnabled)
        #expect(!duplicate.root.isEnabled)
    }

    @Test func aSingleStringIsDistinctFromMembershipInAList() throws {
        let single = try Tree(Builder.tree { $0.property("method", strings: "hvc") })
        let list = try Tree(Builder.tree { $0.property("method", strings: "other", "hvc") })

        #expect(single.root.property("method")?.isString("hvc") == true)
        #expect(list.root.property("method")?.containsString("hvc") == true)
        #expect(list.root.property("method")?.isString("hvc") == false)
    }

    @Test func repeatedWidthsDoNotFallBackToDefaults() throws {
        let tree = try Tree(
            Builder.tree {
                $0.property("#address-cells", cells: 2)
                $0.property("#address-cells", cells: 2)
                $0.node("memory") {
                    $0.property("device_type", strings: "memory")
                    $0.property("reg", cells: 0, 0x1000, 0x100)
                }
            }
        )

        #expect(tree.memory == nil)
    }

    @Test func onlyAnEnabledMemoryNodeWithOneDeviceTypeSuppliesRAM() throws {
        let tree = try Tree(
            Builder.tree {
                $0.node("memory@1000") {
                    $0.property("device_type", strings: "memory")
                    $0.property("status", strings: "disabled")
                    $0.property("reg", cells: 0, 0x1000, 0x100)
                }
                $0.node("cpu@2000") {
                    $0.property("device_type", strings: "cpu", "memory")
                    $0.property("reg", cells: 0, 0x2000, 0x100)
                }
                $0.node("memory@3000") {
                    $0.property("device_type", strings: "memory")
                    $0.property("reg", cells: 0, 0x3000, 0x100)
                }
            }
        )

        #expect(tree.memory == PhysicalAddress(0x3000)..<PhysicalAddress(0x3100))
    }

    @Test func onlyMissingWidthsGetDefaults() throws {
        for name in ["#address-cells", "#size-cells"] {
            let width: UInt32 = name == "#address-cells" ? 2 : 1
            for bytes: [UInt8] in [[], [1], Builder.bigEndian(width) + [0]] {
                let tree = try Tree(
                    Builder.tree {
                        $0.property(name, value: bytes)
                        $0.node("memory") {
                            $0.property("device_type", strings: "memory")
                            $0.property("reg", cells: 0, 0x1000, 0x100)
                        }
                    }
                )

                #expect(tree.memory == nil, "invalid length for \(name)")
            }
        }
    }

    @Test func aPartialLastEntryInvalidatesTheEntireRegisterList() throws {
        let valid = [UInt32(0), 0x1000, 0x100].flatMap(Builder.bigEndian)
        for tail in [[UInt8(0)], Builder.bigEndian(1)] {
            let tree = try Tree(
                Builder.tree {
                    $0.node("memory") {
                        $0.property("device_type", strings: "memory")
                        $0.property("reg", value: valid + tail)
                    }
                }
            )

            #expect(tree.memory == nil, "the first entry cannot hide a truncated last one")
        }
    }

    @Test func theEndTokenMustEndTheStructureBlock() {
        var builder = Builder()
        builder.node("")
        let offset = builder.nextTokenOffset
        builder.token(.end)
        builder.token(.end)

        #expect(throws: DeviceTreeError.malformedStructure(byteOffset: offset)) { try Tree(builder.build()) }
    }

    @Test func theStringsBlockCannotOverlapStructureTokens() {
        var blob = Builder.tree()
        blob.setHeader(.stringsOffset, to: blob.header(.structureOffset))
        blob.setHeader(.stringsByteCount, to: 4)

        #expect(throws: DeviceTreeError.overlappingBlocks) { try Tree(blob) }
    }

    @Test func anOldFormatCannotClaimCompatibilityWithANewerOne() {
        var blob = Builder.tree()
        blob.setHeader(.version, to: 1)

        #expect(throws: DeviceTreeError.unsupportedVersion(lastCompatibleVersion: 16)) { try Tree(blob) }
    }

    @Test func forwardCompatibleBlobsMayHaveUnusedSpaceAfterTheStructure() throws {
        var blob = Builder.tree { $0.property("status", strings: "okay") }
        let start = blob.header(.stringsOffset)
        blob.bytes.insert(contentsOf: [0, 0, 0, 0], at: Int(start))
        blob.setHeader(.stringsOffset, to: start + 4)
        blob.setHeader(.totalSize, to: UInt32(blob.byteCount))
        blob.setHeader(.version, to: 18)
        blob.setHeader(.lastCompatibleVersion, to: 17)

        let tree = try Tree(blob)

        #expect(tree.root.isEnabled)
    }
}
