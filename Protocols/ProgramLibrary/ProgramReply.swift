import someOS

/// The answer to a ``ProgramRequest``.
public struct ProgramReply: ~Copyable, Transferable {
    /// Why there is nothing in it; nil when there is.
    public let refusal: ProgramRefusal?

    /// The program that was asked about. With an image, the one the image was checked against, from the same
    /// revision.
    public let entry: ProgramEntry?

    /// The image's bytes from the start of its first page on, and zeroes after them. Nil unless it was asked for.
    /// The session takes it out.
    public var image: PageBuffer?

    /// How many bytes the image has.
    public let imageByteCount: Int

    /// The answer that there is a program `entry`.
    public init(_ entry: ProgramEntry) {
        refusal = nil
        self.entry = entry
        image = nil
        imageByteCount = 0
    }

    /// The answer with the image of `entry`: the first `byteCount` bytes of `image`.
    public init(_ entry: ProgramEntry, image: consuming PageBuffer, byteCount: Int) {
        refusal = nil
        self.entry = entry
        self.image = consume image
        imageByteCount = byteCount
    }

    /// The answer that gives nothing, for the reason `refusal`.
    public init(refusing refusal: ProgramRefusal) {
        self.refusal = refusal
        entry = nil
        image = nil
        imageByteCount = 0
    }

    /// An answer carries the capability of its image's pages.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { reply, visit in
            PageBuffer?.transferWitness.visitSlots(reply.image, visit)
        }
    }
}
