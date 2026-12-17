import someOS

/// A numbered client image. The original painter sends a whole BGRX screen.
/// A layer upload uses one tightly packed premultiplied BGRA image instead.
/// The compositor receives exclusive ownership of the pages until it replies.
public struct Surface: ~Copyable, Transferable {
    /// The client's pages, checked against the session layout.
    public var pages: PageBuffer

    /// The number of the frame drawn into them, counting from 1.
    public var frame: Int

    /// The surface of `pages`, holding frame `frame`.
    public init(_ pages: consuming PageBuffer, frame: Int) {
        self.pages = pages
        self.frame = frame
    }

    /// A surface carries the capability of its pages.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { surface, visit in PageBuffer.transferWitness.visitSlots(surface.pages, visit) }
    }
}
