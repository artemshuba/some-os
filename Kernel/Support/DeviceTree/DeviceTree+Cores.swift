extension DeviceTree {
    /// The cores the tree describes that the kernel can start: each enabled child of `/cpus` whose
    /// `device_type` is "cpu" and whose `enable-method` names PSCI, as its affinity, in the blob's
    /// order (DTSpec v0.4, sections 3.7 and 3.8; the Linux binding `arm/cpus.yaml`, `enable-method`).
    ///
    /// A core's affinity is the first entry of its `reg`: the affinity fields of its `MPIDR_EL1`,
    /// in one cell or two, with `#size-cells` of `/cpus` 0. A core whose `reg` cannot be read is
    /// left out, as is every core when the tree has no `/cpus`. The boot core is among them when
    /// its node names PSCI too; the caller tells it apart by its affinity.
    public struct Cores: IteratorProtocol {
        /// The name of the node whose children are the cores (DTSpec v0.4, section 3.7).
        private static var containerName: StaticString { "cpus" }

        /// The name of the string that says what kind of device a node is (DTSpec v0.4, section
        /// 2.3.13).
        private static var deviceTypeName: StaticString { "device_type" }

        /// The `device_type` of a core's node (DTSpec v0.4, section 3.8.1).
        private static var coreDeviceType: StaticString { "cpu" }

        /// The name of the string that says how a core is started (DTSpec v0.4, section 3.8.1).
        private static var enableMethodName: StaticString { "enable-method" }

        /// The `enable-method` of a core that PSCI starts (Linux binding `arm/cpus.yaml`).
        private static var startedThroughPSCI: StaticString { "psci" }

        /// The children of `/cpus` not yet looked at; nil when the tree has no `/cpus`.
        private var children: Children?

        /// The cores of `tree`, from the first child of its `/cpus`.
        init(of tree: DeviceTree) {
            var rootChildren = tree.root.children
            while let node = rootChildren.next() {
                if node.name == Self.containerName {
                    children = node.children
                    return
                }
            }
        }

        /// The next core's affinity, or nil after the last.
        public mutating func next() -> UInt64? {
            while let node = children?.next() {
                guard
                    node.isEnabled,
                    node.property(Self.deviceTypeName)?.isString(Self.coreDeviceType) ?? false,
                    node.property(Self.enableMethodName)?.isString(Self.startedThroughPSCI) ?? false,
                    let registers = node.registerBlock(0)
                else {
                    continue
                }

                return registers.start
            }

            return nil
        }
    }

    /// The cores the kernel can start, as ``Cores`` describes them.
    public var cores: Cores {
        Cores(of: self)
    }
}
