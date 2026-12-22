import someOS

/// An answer on a stream, with the page of its request.
@frozen
public struct StreamReply: ~Copyable, Transferable {
    /// How many answers can wait on a stream: the opening, one for each lane, and the end of the stream.
    /// The network service sends no more, and gives up a stream whose server let them pile up.
    public static let capacity = 4

    public let kind: StreamReplyKind

    /// The page of the request, back with the server; nil for answers without one.
    public var page: PageBuffer?

    public init(_ kind: StreamReplyKind, page: consuming PageBuffer? = nil) {
        self.kind = kind
        self.page = page
    }

    /// An answer carries the capability of its page.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { reply, visit in
            PageBuffer?.transferWitness.visitSlots(reply.page, visit)
        }
    }
}
