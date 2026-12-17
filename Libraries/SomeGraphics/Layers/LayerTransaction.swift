/// Two related changes fit in one fixed-size channel message.
public struct LayerTransaction: BitwiseCopyable, Sendable {
    /// Set all properties of a new or existing layer, or remove a live one.
    public struct Change: BitwiseCopyable, Sendable {
        /// The exact generation to modify.
        public let id: LayerID

        /// Nil removes this layer.
        public let layer: Layer?

        public init(_ id: LayerID, _ layer: Layer?) {
            self.id = id
            self.layer = layer
        }
    }

    /// Both changes are validated against the resulting graph.
    let first: Change
    let second: Change?

    public init(_ first: Change, _ second: Change? = nil) {
        self.first = first
        self.second = second
    }
}
