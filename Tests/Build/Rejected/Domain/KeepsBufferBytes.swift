// expect-error: instance method 'withBytes' requires that 'Span<UInt8>' conform to 'Escapable'
import SwiftOS

/// Takes a buffer's bytes out of the closure that lends them, to read them after the buffer has
/// been sent away, when another domain holds its pages. The span lives only inside the closure, so
/// this must not compile.
func readAfterSending(_ buffer: consuming PageBuffer, on sender: borrowing Sender<PageBuffer>) async -> UInt8 {
    let bytes: Span<UInt8> = buffer.withBytes { (bytes: Span<UInt8>) -> Span<UInt8> in bytes }
    try? await sender.send(buffer)
    return bytes[0]
}
