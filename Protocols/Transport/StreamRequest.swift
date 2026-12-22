import someOS

/// A request on a stream, with the page it reads into or writes from.
@frozen
public struct StreamRequest: ~Copyable, Transferable {
    /// How many requests can wait on a stream: one for each lane. The network service gives up a stream
    /// whose server sends more.
    public static let capacity = 2

    public let kind: StreamRequestKind

    /// The page of a read or a write; nil for the end. The network service takes it out, and gives it
    /// back in the answer.
    public var page: PageBuffer?

    public init(_ kind: StreamRequestKind, page: consuming PageBuffer? = nil) {
        self.kind = kind
        self.page = page
    }

    /// A request carries the capability of its page.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { request, visit in
            PageBuffer?.transferWitness.visitSlots(request.page, visit)
        }
    }
}
