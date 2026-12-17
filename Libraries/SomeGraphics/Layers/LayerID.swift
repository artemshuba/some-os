/// A slot in a particular client's namespace. Removing it consumes the generation.
public struct LayerID: BitwiseCopyable, Equatable, Sendable {
    /// Each endpoint also grants read access to its own retained image.
    public enum Owner: Int, BitwiseCopyable, Sendable {
        case back
        case front
    }

    /// The grant that can change this layer.
    public let owner: Owner

    /// Zero-based index within that grant.
    public let slot: Int

    /// Zero is reserved for retired slots.
    public let generation: UInt32

    public init(_ owner: Owner, _ slot: Int, generation: UInt32 = 1) {
        self.owner = owner
        self.slot = slot
        self.generation = generation
    }
}
