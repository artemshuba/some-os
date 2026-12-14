import Foundation
import Support
import Testing

/// The cores a device tree describes: QEMU's two, and small built trees that each show one rule
/// of which cores the kernel can start.
struct DeviceTreeCoreTests {
    private typealias Blob = DeviceTreeBlobBuilder.Blob
    private typealias Tree = DeviceTree<Blob>

    @Test func qemusTwoCoresAreStartedThroughPSCI() throws {
        let url = try #require(
            Bundle.module.url(forResource: "qemu-virt", withExtension: "dtb", subdirectory: "Fixtures"))
        let tree = try Tree(Blob(bytes: [UInt8](Data(contentsOf: url))))

        #expect(Self.affinities(of: tree) == [0, 1], "-smp 2 gives cpu@0 and cpu@1, reg 0 and 1")
    }

    @Test func onlyEnabledCPUsThatNamePSCIAreListed() throws {
        let tree = try Tree(
            DeviceTreeBlobBuilder.tree { root in
                root.node("cpus") { cpus in
                    cpus.property("#address-cells", cells: 1)
                    cpus.property("#size-cells", cells: 0)
                    cpus.node("cpu-map") { $0.node("socket0") }
                    Self.core(0, in: &cpus)
                    Self.core(1, in: &cpus) { $0.property("status", strings: "disabled") }
                    Self.core(2, in: &cpus, enableMethod: "spin-table")
                    Self.core(3, in: &cpus, enableMethod: nil)
                    cpus.node("l2-cache") { $0.property("device_type", strings: "cache") }
                    Self.core(4, in: &cpus)
                }
            })

        #expect(Self.affinities(of: tree) == [0, 4], "a disabled core, another method, none and a cache are left out")
    }

    @Test func anAffinityInTwoCellsKeepsItsThirdLevel() throws {
        let tree = try Tree(
            DeviceTreeBlobBuilder.tree { root in
                root.node("cpus") { cpus in
                    cpus.property("#address-cells", cells: 2)
                    cpus.property("#size-cells", cells: 0)
                    cpus.node("cpu@100000001") { core in
                        core.property("device_type", strings: "cpu")
                        core.property("enable-method", strings: "psci")
                        core.property("reg", cells: 0x1, 0x0001_0001)
                    }
                }
            })

        #expect(Self.affinities(of: tree) == [0x1_0001_0001], "Aff3 in the upper cell, Aff1 and Aff0 in the lower")
    }

    @Test func aTreeWithoutCPUsListsNoCore() throws {
        let tree = try Tree(DeviceTreeBlobBuilder.tree { $0.node("memory@0") })

        #expect(Self.affinities(of: tree).isEmpty)
    }

    @Test func aCoreWithoutRegIsLeftOut() throws {
        let tree = try Tree(
            DeviceTreeBlobBuilder.tree { root in
                root.node("cpus") { cpus in
                    cpus.property("#address-cells", cells: 1)
                    cpus.property("#size-cells", cells: 0)
                    cpus.node("cpu") { core in
                        core.property("device_type", strings: "cpu")
                        core.property("enable-method", strings: "psci")
                    }
                }
            })

        #expect(Self.affinities(of: tree).isEmpty)
    }

    // MARK: - Helpers

    /// Adds `cpu@<affinity>`, a core with one cell of `reg`, and the given `enable-method` unless
    /// it is nil, then whatever `body` adds.
    private static func core(
        _ affinity: UInt32,
        in cpus: inout DeviceTreeBlobBuilder,
        enableMethod: String? = "psci",
        _ body: (inout DeviceTreeBlobBuilder) -> Void = { _ in }
    ) {
        cpus.node("cpu@\(affinity)") { core in
            core.property("device_type", strings: "cpu")
            if let enableMethod {
                core.property("enable-method", strings: enableMethod)
            }
            core.property("reg", cells: affinity)
            body(&core)
        }
    }

    /// Every affinity `tree.cores` gives, in order.
    private static func affinities(of tree: Tree) -> [UInt64] {
        var cores = tree.cores
        var affinities: [UInt64] = []
        while let affinity = cores.next() {
            affinities.append(affinity)
        }

        return affinities
    }
}
