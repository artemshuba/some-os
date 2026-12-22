import Darwin
import StoreFormat

/// A disk image as what a store lies on: the whole file, from its first block.
///
/// It reads and writes the blocks it is asked for and nothing else, so its cost does not grow with the image.
/// The file is locked while it is open: two tools at once would each publish over the other's store.
struct FileMedium: ~Copyable, StoreMedium {
    /// Who may read and write an image this makes.
    private static let newFileMode: mode_t = 0o644

    let blockCount: Int

    /// The open file.
    private let descriptor: Int32

    /// The image at `path`, which must be there. What follows its last whole block is not used.
    ///
    /// - Throws: ``ProgramDiskError/inUse(_:)`` and ``ProgramDiskError/file(_:reason:)``.
    init(openingImageAt path: String) throws(ProgramDiskError) {
        let descriptor = unsafe open(path, O_RDWR | O_CLOEXEC | O_EXLOCK | O_NONBLOCK)

        guard descriptor >= 0 else {
            throw errno == EWOULDBLOCK ? .inUse(path) : .lastFailure(at: path)
        }

        var status = stat()

        guard unsafe fstat(descriptor, &status) == 0 else {
            let failure = ProgramDiskError.lastFailure(at: path)
            close(descriptor)
            throw failure
        }

        guard status.st_mode & S_IFMT == S_IFREG else {
            close(descriptor)
            throw .file(path, reason: "not a regular file")
        }

        self.descriptor = descriptor
        blockCount = Int(status.st_size) / StoreGeometry.blockByteCount
    }

    /// A new image of `byteCount` bytes at `path`, all of it a hole: it takes no room before it is written to.
    ///
    /// - Throws: ``ProgramDiskError/file(_:reason:)``, also when there is a file already.
    init(makingImageAt path: String, byteCount: Int) throws(ProgramDiskError) {
        let descriptor = unsafe open(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_EXLOCK, Self.newFileMode)

        guard descriptor >= 0 else {
            throw .lastFailure(at: path)
        }

        guard ftruncate(descriptor, off_t(byteCount)) == 0 else {
            let failure = ProgramDiskError.lastFailure(at: path)
            close(descriptor)
            unsafe unlink(path)
            throw failure
        }

        self.descriptor = descriptor
        blockCount = byteCount / StoreGeometry.blockByteCount
    }

    deinit {
        close(descriptor)
    }

    func makeBuffer(blockCount: Int) throws(StoreFailure) -> FileBuffer {
        FileBuffer(blockCount: blockCount)
    }

    func read(_ block: Int, into buffer: consuming FileBuffer) async throws(StoreFailure) -> FileBuffer {
        var filled = buffer
        let start = try offset(of: block, count: filled.blockCount)

        let isDone = filled.bytes.withUnsafeMutableBytes { memory in
            Self.transferAll(memory.count) { done in
                unsafe pread(
                    descriptor, memory.baseAddress?.advanced(by: done), memory.count - done, start + off_t(done))
            }
        }

        guard isDone else {
            throw .medium
        }

        return filled
    }

    func write(_ buffer: consuming FileBuffer, at block: Int) async throws(StoreFailure) -> FileBuffer {
        let start = try offset(of: block, count: buffer.blockCount)

        let isDone = buffer.bytes.withUnsafeBytes { memory in
            Self.transferAll(memory.count) { done in
                unsafe pwrite(
                    descriptor, memory.baseAddress?.advanced(by: done), memory.count - done, start + off_t(done))
            }
        }

        guard isDone else {
            throw .medium
        }

        return buffer
    }

    /// `fsync` alone leaves the bytes in the drive's own cache (fsync(2)), so the drive is asked to empty that too,
    /// where the file system can ask it.
    func flush() async throws(StoreFailure) {
        if fcntl(descriptor, F_FULLFSYNC) == 0 {
            return
        }

        guard errno == ENOTSUP, fsync(descriptor) == 0 else {
            throw .medium
        }
    }

    /// Calls `transfer` with how many bytes are done until all of `byteCount` are, and returns whether that came
    /// about. A signal does not count as a failure, and nothing moved does.
    private static func transferAll(_ byteCount: Int, _ transfer: (Int) -> Int) -> Bool {
        var done = 0

        while done < byteCount {
            let count = transfer(done)

            if count < 0, errno == EINTR {
                continue
            }

            guard count > 0 else {
                return false
            }

            done += count
        }

        return true
    }

    /// Where the `count` blocks from `block` on start in the file.
    ///
    /// - Throws: ``StoreFailure/medium`` when the image does not have them all: a write must not make it longer.
    private func offset(of block: Int, count: Int) throws(StoreFailure) -> off_t {
        guard block >= 0, count <= blockCount, block <= blockCount - count else {
            throw .medium
        }

        return off_t(block * StoreGeometry.blockByteCount)
    }
}
