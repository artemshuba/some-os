/// What is wrong with a bundle's table (``BundleTable``): the kernel image was linked wrong.
public enum BundleTableError: Error, Equatable, Sendable {
    /// The table has more rows than there are programs.
    case tooManyRows

    /// A row names an ID no program has.
    case unknownID

    /// Two rows name the same program.
    case repeatedID

    /// What went wrong, in words for the line that reports it.
    public var reason: StaticString {
        switch self {
        case .tooManyRows: "the bundle's table has more rows than there are programs"
        case .unknownID: "a row of the bundle's table names no program"
        case .repeatedID: "two rows of the bundle's table name the same program"
        }
    }
}
