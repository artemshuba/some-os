// expect-error: 'page' used after consume
import SwiftOS

/// Writes to a page after giving it to a virtio request, when the device may write it too. Adding
/// it consumes the buffer, so this must not compile.
func writeAfterChaining(_ page: consuming PageBuffer) {
    var chain = VirtioWritableChain()
    let whole = chain.add(page)
    chain.deviceWrites(whole, bytes: 0..<4096)
    page.withMutableBytes { bytes in bytes[0] = 1 }
}
