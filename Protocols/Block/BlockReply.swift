import SwiftOS

/// A disk's answer to a ``BlockRequest``: how it went, and the request's buffer back.
public struct BlockReply: ~Copyable, Transferable {
    /// How it went.
    public let result: BlockResult

    /// What the disk is, for a request to measure it; nil for the others.
    public let geometry: BlockGeometry?

    /// The request's buffer, read into for a read that is done; nil for a flush. The client takes
    /// it out.
    public var buffer: PageBuffer?

    /// The answer `result`, giving back `buffer`.
    public init(_ result: BlockResult, giving buffer: consuming PageBuffer?) {
        self.result = result
        self.buffer = buffer
        geometry = nil
    }

    /// The answer that the disk is as `geometry` says.
    public init(_ geometry: BlockGeometry) {
        result = .done
        self.geometry = geometry
        buffer = nil
    }

    /// An answer carries the capability of its buffer.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { reply, visit in
            PageBuffer?.transferWitness.visitSlots(reply.buffer, visit)
        }
    }
}
