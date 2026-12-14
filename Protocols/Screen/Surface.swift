import SwiftOS

/// A frame a painter drew, on its way to the compositor and back: the painter's own pages, the
/// size of the screen (``Screen``), and the number of the frame drawn into them.
///
/// The pages move, uncopied, with the surface: the compositor reads them, and gives the surface
/// back once the screen showed it.
public struct Surface: ~Copyable, Transferable {
    /// The pages, ``Screen/framePages`` of them, in the screen's layout.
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
