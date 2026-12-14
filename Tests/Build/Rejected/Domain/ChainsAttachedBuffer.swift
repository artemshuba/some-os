// expect-error: cannot convert value of type 'AttachedBuffer' to expected argument type 'PageBuffer'
import SwiftOS

/// Gives a request an attached frame's bytes, which would let the device write a buffer the domain
/// keeps drawing into. A request names an attached buffer only by its memory entries, so this must
/// not compile.
func chainAttachedFrame(_ frame: consuming AttachedBuffer, on device: borrowing VirtioDevice) {
    var chain = VirtioWritableChain()
    let whole = chain.add(frame)
    chain.deviceWrites(whole, bytes: 0..<4096)
}
