/// One of the buffers of a virtio request: what names it in the request's segments, and in the
/// answer that returns it (``UsedChain/take(_:)``).
public struct ChainBuffer: Equatable, Sendable {
    /// Its place among the request's buffers, counted from zero.
    package let index: Int

    /// The buffer at `index` of a request.
    package init(index: Int) {
        self.index = index
    }
}
