/// Why page frames could not be handed out.
public enum PageFrameError: Error, Equatable {
    /// No run of free frames is as long as the one asked for. Nothing was taken.
    case outOfMemory

    /// The count asked for is zero, negative, or more than the allocator manages.
    case invalidCount

    /// What went wrong, in words for a panic message.
    public var reason: StaticString {
        switch self {
        case .outOfMemory:
            "no free run of page frames is long enough"
        case .invalidCount:
            "a run of page frames must hold at least one frame and no more than there are"
        }
    }
}
