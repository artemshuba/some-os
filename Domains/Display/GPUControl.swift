import SwiftOS

/// The GPU's control queue as the display uses it: one page for every command and its response,
/// sent as a chain (virtio 1.3, 5.7.6.7). The command lies at the page's start, which the device
/// reads; for an attachment, the memory entries the kernel writes follow it; the response lies past
/// the middle of the page, which the device writes.
///
/// Every command asks for a fence, so the device answers only once it is done (5.7.6.5).
struct GPUControl: ~Copyable {
    /// The bytes of a command's or a response's header, `virtio_gpu_ctrl_hdr`: `le32 type`, `le32
    /// flags`, `le64 fence_id`, `le32 ctx_id`, `u8 ring_idx` and three bytes of padding.
    private static let headerByteCount = 24

    /// Where the flags lie in the header.
    private static let flagsOffset = 4

    /// Where the fence's id lies in the header.
    private static let fenceOffset = 8

    /// The bytes of the fence's id.
    private static let fenceByteCount = 8

    /// Where the context's id lies in the header, zero in 2D; the ring's index and the padding
    /// follow it, zero too.
    private static let contextOffset = 16

    /// Where the ring's index and the padding lie in the header, zero.
    private static let ringOffset = 20

    /// `VIRTIO_GPU_FLAG_FENCE`: the device answers only once the command is done.
    private static let fenceFlag: UInt32 = 1

    /// Where the response starts in the page: past every command's bytes.
    private static let responseOffset = 2048

    /// The bytes the device may write for a response: more than the largest it gives, the display
    /// information's 408.
    private static let responseByteCount = 512

    /// The bytes of a word.
    private static let wordByteCount = 4

    /// The page of commands and responses, while it is not with the device.
    private var page: PageBuffer?

    /// The fence's id of the next command.
    private var nextFence: UInt64 = 1

    /// The control queue over `page`.
    init(page: consuming PageBuffer) {
        self.page = consume page
    }

    /// Sends `command` with `words` after its header, and returns the response with
    /// `replyWordCount` words of its data; nil when the device or the page is lost.
    mutating func send(
        _ command: GPUCommand,
        _ words: [UInt32],
        replyWordCount: Int = 0,
        on device: borrowing VirtioDevice
    ) async -> GPUReply? {
        guard var request = page.take() else {
            return nil
        }

        let byteCount = write(command, words, into: &request)
        var chain = VirtioChain()
        let part = chain.add(request)
        chain.deviceReads(part, bytes: 0..<byteCount)
        return await finish(chain, part, replyWordCount: replyWordCount, on: device)
    }

    /// Sends `RESOURCE_ATTACH_BACKING`: `frame` backs `resource`, named by the memory entries the
    /// kernel writes (virtio 1.3, 5.7.6.8). Returns the response, as ``send(_:_:replyWordCount:on:)``
    /// does.
    mutating func attach(
        _ frame: borrowing AttachedBuffer,
        to resource: UInt32,
        on device: borrowing VirtioDevice
    ) async -> GPUReply? {
        guard var request = page.take() else {
            return nil
        }

        let entryCount = UInt32(AttachedBuffer.memoryEntryCount)
        let byteCount = write(.attachBacking, [resource, entryCount], into: &request)
        var chain = VirtioChain()
        let part = chain.add(request)
        chain.deviceReads(part, bytes: 0..<byteCount)
        chain.deviceReadsMemoryEntries(of: frame)
        return await finish(chain, part, replyWordCount: 0, on: device)
    }

    /// Adds the response's segment to `chain`, whose command is `part`, has `device` do it, and
    /// takes the page back; returns the response with `replyWordCount` words of its data.
    private mutating func finish(
        _ chain: consuming VirtioChain,
        _ part: ChainBuffer,
        replyWordCount: Int,
        on device: borrowing VirtioDevice
    ) async -> GPUReply? {
        var writable = chain.thenDeviceWrites()
        writable.deviceWrites(part, bytes: Self.responseOffset..<Self.responseOffset + Self.responseByteCount)

        do throws(VirtioError) {
            var used = try await device.submit(writable).completion()
            let returned = used.take(part)
            let written = used.writtenByteCount
            let reply = returned.withBytes { bytes in
                Self.reply(in: bytes, writtenByteCount: written, wordCount: replyWordCount)
            }
            page = consume returned
            return reply
        } catch {
            return nil
        }
    }

    /// Writes `command`'s header with the next fence, then `words`, into the start of `page`, and
    /// clears the response's type, so a response the device never wrote is not taken for done;
    /// returns the command's bytes.
    private mutating func write(_ command: GPUCommand, _ words: [UInt32], into page: inout PageBuffer) -> Int {
        let fence = nextFence
        nextFence += 1

        return page.withMutableBytes { bytes in
            Self.store(UInt64(command.rawValue), byteCount: Self.wordByteCount, at: 0, in: &bytes)
            Self.store(UInt64(Self.fenceFlag), byteCount: Self.wordByteCount, at: Self.flagsOffset, in: &bytes)
            Self.store(fence, byteCount: Self.fenceByteCount, at: Self.fenceOffset, in: &bytes)
            Self.store(0, byteCount: Self.wordByteCount, at: Self.contextOffset, in: &bytes)
            Self.store(0, byteCount: Self.wordByteCount, at: Self.ringOffset, in: &bytes)

            for (index, word) in words.enumerated() {
                let offset = Self.headerByteCount + index * Self.wordByteCount
                Self.store(UInt64(word), byteCount: Self.wordByteCount, at: offset, in: &bytes)
            }

            Self.store(UInt64(GPUReply.noType), byteCount: Self.wordByteCount, at: Self.responseOffset, in: &bytes)
            return Self.headerByteCount + words.count * Self.wordByteCount
        }
    }

    /// The response in `bytes`, of which the device says it wrote `writtenByteCount`: its type and
    /// the first `wordCount` words of its data. Only what the device says it wrote is read (virtio
    /// 1.3, 2.7.8.2): short of a header, the response has no type (``GPUReply/noType``); short of the
    /// words, it has none.
    private static func reply(in bytes: Span<UInt8>, writtenByteCount: Int, wordCount: Int) -> GPUReply {
        guard writtenByteCount >= headerByteCount else {
            return GPUReply(type: GPUReply.noType, words: [])
        }

        let type: UInt32 = load(at: responseOffset, in: bytes)

        guard writtenByteCount >= headerByteCount + wordCount * wordByteCount else {
            return GPUReply(type: type, words: [])
        }

        var words: [UInt32] = []

        for index in 0..<wordCount {
            words.append(load(at: responseOffset + headerByteCount + index * wordByteCount, in: bytes))
        }

        return GPUReply(type: type, words: words)
    }

    /// Stores the low `byteCount` bytes of `value` at `offset` in `bytes`, least significant first:
    /// the device's fields are little-endian (virtio 1.3, 1.4).
    private static func store(_ value: UInt64, byteCount: Int, at offset: Int, in bytes: inout MutableSpan<UInt8>) {
        for index in 0..<byteCount {
            bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (index * UInt8.bitWidth))
        }
    }

    /// The little-endian 32-bit word at `offset` in `bytes`.
    private static func load(at offset: Int, in bytes: Span<UInt8>) -> UInt32 {
        var value: UInt32 = 0

        for index in 0..<wordByteCount {
            value |= UInt32(bytes[offset + index]) << (index * UInt8.bitWidth)
        }

        return value
    }
}
