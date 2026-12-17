extension DeviceTree {
    /// The boot arguments of the sole /chosen node. DTSpec v0.4 §3.6 defines bootargs
    /// as one optional string. Use `isString` to match a complete command line.
    /// - Context: Early boot or thread. Reads the existing blob without allocating.
    public var bootArguments: Property? {
        var children = root.children
        var arguments: Property?
        while let child = children.next() {
            if child.name == "chosen" {
                guard arguments == nil, let property = child.property("bootargs") else { return nil }
                arguments = property
            }
        }

        return arguments
    }
}
