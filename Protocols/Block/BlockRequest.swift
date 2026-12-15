import SwiftOS

/// One request to a disk: what to do, from which sector, the buffer to read into or write from, and
/// the sender to answer on.
///
/// The buffer travels with the request and comes back in the answer (``BlockReply``), so a disk
/// reads into the client's own pages and writes from them, and nothing is copied.
public struct BlockRequest: ~Copyable, Transferable {
    /// The bytes of one sector: what a disk reads and writes at a time (virtio 1.3, 5.2.6).
    public static let sectorByteCount = 512

    /// What the client asks.
    public let operation: BlockOperation

    /// The first sector it reads or writes; 0 for the others.
    public let sector: UInt64

    /// The buffer it reads into or writes from, whose size is a whole number of sectors; nil for the
    /// others. The disk takes it out to give it to its device.
    public var buffer: PageBuffer?

    /// Where the disk answers.
    public let reply: Sender<BlockReply>

    /// A request to say what the disk is, answered on `reply`. It waits its turn as any other, so what was
    /// asked before it is done by then.
    public static func measure(replyingOn reply: consuming Sender<BlockReply>) -> BlockRequest {
        BlockRequest(operation: .measure, sector: 0, buffer: nil, reply: reply)
    }

    /// A request to read sectors from `sector` into `buffer`, as many as it holds, answered on
    /// `reply`.
    public static func read(
        sector: UInt64, into buffer: consuming PageBuffer, replyingOn reply: consuming Sender<BlockReply>
    ) -> BlockRequest {
        BlockRequest(operation: .read, sector: sector, buffer: buffer, reply: reply)
    }

    /// A request to write `buffer` to the sectors from `sector`, answered on `reply`.
    public static func write(
        sector: UInt64, from buffer: consuming PageBuffer, replyingOn reply: consuming Sender<BlockReply>
    ) -> BlockRequest {
        BlockRequest(operation: .write, sector: sector, buffer: buffer, reply: reply)
    }

    /// A request to flush the disk's writes, answered on `reply`.
    public static func flush(replyingOn reply: consuming Sender<BlockReply>) -> BlockRequest {
        BlockRequest(operation: .flush, sector: 0, buffer: nil, reply: reply)
    }

    /// A request carries the capabilities of its buffer and its answer's sender.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { request, visit in
            PageBuffer?.transferWitness.visitSlots(request.buffer, visit)
            Sender<BlockReply>.transferWitness.visitSlots(request.reply, visit)
        }
    }

    /// The request to do `operation` from `sector` with `buffer`, answered on `reply`.
    private init(
        operation: BlockOperation, sector: UInt64, buffer: consuming PageBuffer?,
        reply: consuming Sender<BlockReply>
    ) {
        self.operation = operation
        self.sector = sector
        self.buffer = buffer
        self.reply = reply
    }
}
