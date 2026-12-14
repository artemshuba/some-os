// expect-error: 'buffer' used after consume
import SwiftOS

/// Writes to a buffer after sending it, when another domain holds its pages. Sending consumes the
/// buffer, so this must not compile.
func writeAfterSending(_ buffer: consuming PageBuffer, on sender: borrowing Sender<PageBuffer>) async {
    try? await sender.send(buffer)
    buffer.withMutableBytes { bytes in bytes[0] = 1 }
}
