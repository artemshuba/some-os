/// Why a mapping could not be made.
///
/// A failed `map` may have mapped the part of the range below the failure; that part is mapped
/// correctly and stays mapped.
public enum MappingError: Error, Equatable {
    /// The range or the address it was to be mapped at does not start and end on a page boundary.
    /// The caller rounds to pages first.
    case notPageAligned

    /// The range, or the address it was to be mapped at, reaches past the 48 bits the tables
    /// translate. The caller has an address the kernel cannot use.
    case outsideAddressSpace

    /// A different mapping already covers this address. Mappings are never replaced, so the
    /// caller's idea of the address space is wrong.
    case alreadyMapped(VirtualAddress)

    /// The table frame source ran out before every table the mapping needs was made.
    case outOfTableFrames

    /// The error as a sentence for `panic`.
    public var reason: StaticString {
        switch self {
        case .notPageAligned: "a mapping is not aligned to pages"
        case .outsideAddressSpace: "a mapping lies outside the translated address space"
        case .alreadyMapped: "a mapping would replace another mapping"
        case .outOfTableFrames: "there are no page frames left for translation tables"
        }
    }
}
