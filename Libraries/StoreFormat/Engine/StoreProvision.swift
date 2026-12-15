/// What whoever grants an extent says of it.
public enum StoreProvision: Equatable, Sendable {
    /// It should hold a store. Nothing is ever made in it.
    case existing

    /// It may be new: a store is made in it if it holds none and bears the mark of a new extent that
    /// starts at block `firstBlock` of its disk.
    case fresh(firstBlock: Int)
}
