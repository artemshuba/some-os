/// Why a box could not be made, or could not have a mapping it needed.
public enum BoxError: Error, Equatable, Sendable {
    /// All 255 address space identifiers are held by boxes that have not ended.
    case noAddressSpaceIdentifier

    /// The box's budget of page frames is spent.
    case outOfFrames

    /// The mapping lies outside the box's region, or is not whole pages.
    case outsideRegion

    /// The program's bytes do not fit the pages they are loaded into.
    case contentTooLarge

    /// The program is not an ELF executable a box can run.
    case invalidProgram(ELFError)

    /// What went wrong, in words for the line that reports it.
    public var reason: StaticString {
        switch self {
        case .noAddressSpaceIdentifier: "no address space identifier is free"
        case .outOfFrames: "out of page frames"
        case .outsideRegion: "a mapping outside the box's region"
        case .contentTooLarge: "a program larger than its pages"
        case .invalidProgram(let error): error.reason
        }
    }
}
