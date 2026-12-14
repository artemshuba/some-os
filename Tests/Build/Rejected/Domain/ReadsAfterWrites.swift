// expect-error: value of type 'VirtioWritableChain' has no member 'deviceReads'
import SwiftOS

/// Gives the device a segment to read after one it writes, which the standard forbids (virtio 1.3,
/// 2.7.4.2). Once a request has moved on to the segments the device writes, it has no way to add one
/// the device reads, so this must not compile.
func readAfterWriting(_ header: consuming PageBuffer, _ data: consuming PageBuffer) {
    var chain = VirtioChain()
    let command = chain.add(header)
    chain.deviceReads(command, bytes: 0..<16)

    var writing = chain.thenDeviceWrites()
    let bytes = writing.add(data)
    writing.deviceWrites(bytes, bytes: 0..<512)
    writing.deviceReads(command, bytes: 16..<32)
}
