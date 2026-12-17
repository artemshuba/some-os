extension DeviceTree {
    /// Whether the sole /chosen node supplies exactly this command line.
    /// DTSpec v0.4 §3.6 defines bootargs as one optional string.
    /// - Context: Early boot or thread. Reads the existing blob without allocating.
    public func hasBootArguments(_ arguments: StaticString) -> Bool {
        var children = root.children
        var found = false
        while let child = children.next() {
            if child.name == "chosen" {
                guard !found, child.property("bootargs")?.isString(arguments) == true else { return false }
                found = true
            }
        }

        return found
    }
}
