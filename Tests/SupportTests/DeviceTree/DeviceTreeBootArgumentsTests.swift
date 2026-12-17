import Support
import Testing

/// A direct boot must opt in to a focused test with one unambiguous command line.
struct DeviceTreeBootArgumentsTests {
    private static func matches(_ build: (inout DeviceTreeBlobBuilder) -> Void) throws -> Bool {
        try DeviceTree(DeviceTreeBlobBuilder.tree(build)).bootArguments?.isString("test=storage") == true
    }

    @Test func onlyTheCompleteStringMatches() throws {
        let exact = try Self.matches { root in
            root.node("chosen") { $0.property("bootargs", strings: "test=storage") }
        }
        #expect(exact)
        for text in ["", "test=store", "test=storage extra", "other test=storage", "test=storage\0other"] {
            let other = try Self.matches { root in
                root.node("chosen") { $0.property("bootargs", strings: text) }
            }
            #expect(!other)
        }
    }

    @Test func diskAndStorageAreSeparateProfiles() throws {
        for text in ["test=disk", "test=storage", "test=disk test=storage", "test=disk\0test=storage"] {
            let tree = try DeviceTree(
                DeviceTreeBlobBuilder.tree { root in
                    root.node("chosen") { $0.property("bootargs", strings: text) }
                })
            let arguments = try #require(tree.bootArguments)
            #expect(arguments.isString("test=disk") == (text == "test=disk"))
            #expect(arguments.isString("test=storage") == (text == "test=storage"))
        }
    }

    @Test func absentMisplacedOrUnterminatedArgumentsDoNotMatch() throws {
        let absent = try Self.matches { _ in }
        let misplaced = try Self.matches { root in
            root.node("other") { $0.node("chosen") { $0.property("bootargs", strings: "test=storage") } }
        }
        let unterminated = try Self.matches { root in
            root.node("chosen") { $0.property("bootargs", value: Array("test=storage".utf8)) }
        }
        #expect(!absent && !misplaced && !unterminated)
    }

    @Test func repeatedPropertiesAndNodesDoNotMatch() throws {
        let properties = try Self.matches { root in
            root.node("chosen") {
                $0.property("bootargs", strings: "test=storage")
                $0.property("bootargs", strings: "test=storage")
            }
        }
        let nodes = try Self.matches { root in
            root.node("chosen") { $0.property("bootargs", strings: "test=storage") }
            root.node("chosen") { $0.property("bootargs", strings: "test=storage") }
        }
        #expect(!properties && !nodes)
    }
}
