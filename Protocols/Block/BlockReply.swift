import SwiftOS

/// A disk's answer to a ``BlockRequest``: how it went, and the request's buffer back.
public struct BlockReply: ~Copyable, Transferable {
    /// How it went.
    public let result: BlockResult

    /// The request's buffer, read into for a read that is done; nil for a flush. The client takes
    /// it out.
    public var buffer: PageBuffer?

    /// The answer `result`, giving back `buffer`.
    public init(_ result: BlockResult, giving buffer: consuming PageBuffer?) {
        self.result = result
        self.buffer = buffer
    }

    /// An answer carries the capability of its buffer.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { reply, visit in
            PageBuffer?.transferWitness.visitSlots(reply.buffer, visit)
        }
    }
}
