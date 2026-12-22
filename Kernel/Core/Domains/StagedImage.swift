import Arch
import Support
import someOS

/// An executable file in a page buffer the kernel holds: the image of a program the kernel does not carry.
///
/// There is none of a file a box cannot run: the file is checked when the image is made, before anything is
/// started for it. Whoever filled the buffer gave it up when it sent it, so the bytes stay as they were
/// checked. Dropping the image gives the buffer back to the allowance it came from.
///
/// - Context: Thread, as kernel code.
struct StagedImage: ~Copyable {
    /// The file's bytes, to read while the image lives.
    let bytes: MappedBytes

    /// What the headers in ``bytes`` say, checked.
    let program: ELFImage

    /// What keeps the frames behind ``bytes``.
    private let buffer: PageBuffer

    /// The file in the first `byteCount` bytes of `buffer`; nil when the kernel does not hold the buffer, or
    /// when it cannot hold that many bytes. The buffer goes back then, and also when this throws.
    ///
    /// - Throws: the ``ELFError`` that says what about the file a box cannot run.
    init?(_ buffer: consuming PageBuffer, byteCount: Int) throws(ELFError) {
        guard let frames = DomainServices.frames(of: buffer), byteCount > 0, byteCount <= frames.byteCount else {
            return nil
        }

        let start = PhysicalAddress(UInt64(frames.start))
        let bytes = MappedBytes(addresses: start..<start.advanced(by: UInt64(byteCount)))
        let program = try ELFImage(reading: bytes, within: BoxLayout.programArea)

        self.bytes = bytes
        self.program = program
        self.buffer = buffer
    }
}
