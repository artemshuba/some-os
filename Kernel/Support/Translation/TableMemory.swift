/// Reads and writes the entries of translation table pages, by physical address.
///
/// The machine does it through pointers, in the one bottom-layer type that may turn a physical
/// address into one; the host tests keep the entries in a dictionary. A table is one page of
/// ``TranslationGeometry/entriesPerTable`` 64-bit entries.
public protocol TableMemory: ~Copyable {
    /// Entry `index` of the table page at `table`.
    func entry(_ index: Int, ofTableAt table: PhysicalAddress) -> UInt64

    /// Writes `value` to entry `index` of the table page at `table`.
    mutating func setEntry(_ index: Int, ofTableAt table: PhysicalAddress, to value: UInt64)
}
