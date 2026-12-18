import Screen
import SomeGraphics
import someOS

/// The compositor owns the retained copy and at most one unpublished candidate per grant.
struct LayerImage: ~Copyable {
    /// Pages of one complete premultiplied image.
    static var pages: Int { LayerOutput.imageBytes / PageBuffer.pageByteCount }

    /// Retained until the session ends.
    private(set) var pixels: PageBuffer

    private var pending: Surface?

    init(_ allowance: borrowing PageAllowance) throws(PageError) {
        pixels = try allowance.take(pages: Self.pages)
    }

    /// Release any uncommitted frame on disconnect.
    mutating func abandon() {
        pending = nil
    }

    /// A valid replacement takes the pending slot. Invalid uploads leave it untouched.
    mutating func accept(
        _ request: consuming LayerRequest, by owner: LayerID.Owner, in scene: inout LayerScene
    ) -> LayerRequest.Reply {
        if let image = request.image {
            guard image.pages.byteCount == LayerOutput.imageBytes, request.transaction == nil else {
                return Pair(.refused, consume image)
            }

            let old = pending.take()
            pending = consume image
            return Pair(old == nil ? .queued : .replaced, old)
        }

        let candidate = pending.take()
        guard let transaction = request.transaction,
            (try? scene.commit(transaction, by: owner, replacingImage: candidate != nil)) != nil
        else { return Pair(.refused, candidate) }

        if let image = candidate {
            image.pages.withBytes { source in
                pixels.withMutableBytes { destination in
                    for i in 0..<source.count {
                        destination[i] = source[i]
                    }
                }
            }

            return Pair(.shown, consume image)
        }

        return Pair(.shown, nil)
    }
}
