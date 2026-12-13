import _Concurrency

/// The right to write lines to the console, under the domain's name.
///
/// A capability: holding one is having the right, and nothing else gives it. A domain cannot make
/// one, since its initializer is the kernel's, nor copy one, since it is `~Copyable`; it has the
/// consoles it was handed. The value names a slot of the kernel's, never an object, so it points
/// into nobody's heap.
public struct Console: ~Copyable, Sendable {
    /// The kernel's slot this capability names.
    package let slot: Int

    /// The capability for `slot`. Only the kernel makes one.
    package init(slot: Int) {
        self.slot = slot
    }

    /// Writes `line` and a line ending. The line appears under the domain's name, whole, even when
    /// it is longer than the console's buffer; the domain waits while the buffer is full.
    public func write(_ line: String) async {
        KernelLink.services.write(line, toConsole: slot)
    }
}
