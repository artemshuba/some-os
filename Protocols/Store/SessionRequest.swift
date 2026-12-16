import StoreFormat
import SwiftOS

/// One request on an open session: what to do, the names, the digest, the revision, the run of bytes and the
/// buffer it needs, and the sender to answer on.
///
/// The buffer travels with the request and comes back in the answer (``SessionReply``): the storage
/// domain sends the same pages to the disk, and no byte is copied on the way.
public struct SessionRequest: ~Copyable, Transferable {
    /// What the client asks.
    public let operation: SessionOperation

    /// The entry it is about; nil when it is about none.
    public let name: StoreName?

    /// The name the entry is to have; nil when it keeps its own.
    public let newName: StoreName?

    /// The object it is about; nil when it is about none.
    public let digest: Digest?

    /// The revision it is about; nil when it is about none.
    public let revision: UInt64?

    /// The bytes of a large value it is about; nil when it is about none.
    public let run: ByteRun?

    /// The pages of the object or of the run to read or to store; nil for the others. The storage domain takes
    /// it out.
    public var buffer: PageBuffer?

    /// Where the storage domain answers.
    public let reply: Sender<SessionReply>

    /// A request to do `operation` with what it needs, answered on `reply`.
    public init(
        _ operation: SessionOperation,
        name: StoreName? = nil,
        newName: StoreName? = nil,
        digest: Digest? = nil,
        revision: UInt64? = nil,
        run: ByteRun? = nil,
        buffer: consuming PageBuffer? = nil,
        replyingOn reply: consuming Sender<SessionReply>
    ) {
        self.operation = operation
        self.name = name
        self.newName = newName
        self.digest = digest
        self.revision = revision
        self.run = run
        self.buffer = buffer
        self.reply = reply
    }

    /// A request carries the capabilities of its buffer and its answer's sender.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { request, visit in
            PageBuffer?.transferWitness.visitSlots(request.buffer, visit)
            Sender<SessionReply>.transferWitness.visitSlots(request.reply, visit)
        }
    }
}
