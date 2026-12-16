import StoreFormat
import SwiftOS

/// The answer to a ``SessionRequest``: how it went, what was found, and the request's buffer back.
public struct SessionReply: ~Copyable, Transferable {
    /// How it went.
    public let result: StoreResult

    /// The object found or stored; nil when there is none.
    public let digest: Digest?

    /// How many blocks of ``StoreGeometry/blockByteCount`` bytes that object takes in the store: what a
    /// buffer to read it into must hold.
    public let blockCount: Int

    /// The revision a commit made; 0 for the others.
    public let revision: UInt64

    /// How many bytes the large value has, or how many of them were read; nil when the request was about none, or
    /// there is none.
    public let byteCount: UInt64?

    /// What to wait for room with; nil unless the result is ``StoreResult/reclaiming``.
    public let ticket: SpaceTicket?

    /// The request's buffer, read into for a read that is done, with nothing in it after the object. Nil when
    /// the request was refused: the buffer went with it. The client takes it out.
    public var buffer: PageBuffer?

    /// The answer `result`, with what was found and `buffer` given back.
    public init(
        _ result: StoreResult,
        digest: Digest? = nil,
        blockCount: Int = 0,
        revision: UInt64 = 0,
        byteCount: UInt64? = nil,
        giving buffer: consuming PageBuffer? = nil
    ) {
        self.result = result
        self.digest = digest
        self.blockCount = blockCount
        self.revision = revision
        self.byteCount = byteCount
        ticket = nil
        self.buffer = buffer
    }

    /// The answer that there is no room now, and that `ticket` is to wait for some with.
    public init(waitingWith ticket: SpaceTicket) {
        result = .reclaiming
        digest = nil
        blockCount = 0
        revision = 0
        byteCount = nil
        self.ticket = ticket
        buffer = nil
    }

    /// An answer carries the capability of its buffer.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { reply, visit in
            PageBuffer?.transferWitness.visitSlots(reply.buffer, visit)
        }
    }
}
