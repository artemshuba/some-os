import SomeGraphics
import someOS

/// The channel identifies the grant. An upload stages one complete image. A commit publishes
/// metadata and the staged image together, or just metadata when no upload is pending.
@frozen
public struct LayerRequest: ~Copyable, Transferable {
    /// Replies return the corresponding upload, if any, with its original frame number.
    public typealias Reply = Pair<Result, Surface?>

    /// The kernel introduces one of these to the compositor for each grant.
    public typealias Endpoint = Pair<Receiver<LayerRequest>, Sender<Reply>>

    /// Only shown means that the driver completed the transfer and flush.
    public enum Result: UInt8, BitwiseCopyable, Transferable {
        case queued
        case replaced
        case refused
        case shown
    }

    /// The next complete image, consumed on upload.
    public var image: Surface?

    /// One atomic graph change, present only for a commit.
    public let transaction: LayerTransaction?

    public init(upload image: consuming Surface) {
        self.image = consume image
        transaction = nil
    }

    public init(commit transaction: LayerTransaction) {
        image = nil
        self.transaction = transaction
    }

    /// Only the optional image can move a capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { request, visit in
            Surface?.transferWitness.visitSlots(request.image, visit)
        }
    }
}
