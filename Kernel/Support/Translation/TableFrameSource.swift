/// Gives page frames for new translation tables.
///
/// A frame it gives becomes part of the tree for good: tables are never freed in this kernel,
/// because mappings are never removed.
public protocol TableFrameSource: ~Copyable {
    /// The physical address of a page frame the tree may use as a new table, or nil when there is
    /// none left; the mapping then fails with ``MappingError/outOfTableFrames``. The frame's
    /// content does not matter: the tree fills it before linking it.
    mutating func takeTableFrame() -> PhysicalAddress?
}
