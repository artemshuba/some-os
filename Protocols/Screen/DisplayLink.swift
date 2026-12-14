import SwiftOS

/// What the compositor is given for each life of the display: the ends of the two channels the
/// display's frame travels on.
///
/// The display hands its frame over on ``frames``, free to draw into; the compositor draws into it
/// and gives it back on ``drawn``, and the display has the screen show it and hands it over again.
/// When the display's life ends, both channels close with it, and the compositor waits for the next
/// life's link.
public struct DisplayLink: ~Copyable, Transferable {
    /// Where the display hands its frame over.
    public let frames: Receiver<AttachedBuffer>

    /// Where the compositor gives the frame back, drawn, to be shown.
    public let drawn: Sender<AttachedBuffer>

    /// The link of `frames` and `drawn`.
    public init(frames: consuming Receiver<AttachedBuffer>, drawn: consuming Sender<AttachedBuffer>) {
        self.frames = frames
        self.drawn = drawn
    }

    /// A link carries the capabilities of both its channels' ends.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { link, visit in
            Receiver<AttachedBuffer>.transferWitness.visitSlots(link.frames, visit)
            Sender<AttachedBuffer>.transferWitness.visitSlots(link.drawn, visit)
        }
    }
}
