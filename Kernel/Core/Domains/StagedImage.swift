import Arch
import Support
import someOS

/// An executable file in a page buffer the kernel holds: the image of a program the kernel does not carry.
///
/// Whoever filled the buffer gave it up when it sent it, so the bytes stay as they were checked. Dropping
/// the image gives the buffer back to the allowance it came from.
///
/// - Context: Thread, as kernel code.
struct StagedImage: ~Copyable {
    /// The file's bytes, to read while the image lives.
    let bytes: MappedBytes

    /// What keeps the frames behind ``bytes``.
    private let buffer: PageBuffer

    /// The file in the first `byteCount` bytes of `buffer`; nil when the kernel does not hold the buffer, or
    /// when it cannot hold that many bytes. The buffer goes back then.
    init?(_ buffer: consuming PageBuffer, byteCount: Int) {
        guard let frames = DomainServices.frames(of: buffer), byteCount > 0, byteCount <= frames.byteCount else {
            return nil
        }

        let start = PhysicalAddress(UInt64(frames.start))
        bytes = MappedBytes(addresses: start..<start.advanced(by: UInt64(byteCount)))
        self.buffer = buffer
    }
}
