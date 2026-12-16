import someOS

/// A bounded piece of the console stream. The last packet of a batch requests presentation.
public struct TerminalPacket: BitwiseCopyable, Transferable {
    /// Distinguishes boot facts and the prompt without interpreting their text.
    public enum Kind: BitwiseCopyable, Sendable {
        case summary(BootInfo)
        case output
        case prompt
        case blink
    }

    /// The channel carries values only. No array points back into the sender's heap.
    public var bytes = InlineArray<128, UInt8>(repeating: 0)
    public var count = 0
    public var present = false
    public let kind: Kind

    /// An empty packet in one role.
    public init(_ kind: Kind) {
        self.kind = kind
    }
}
