import Block
import SwiftOS

/// One request to the virtio block device, built as a chain (virtio 1.3, 5.2.6): the header's 16
/// bytes, which the device reads; the data, which it reads for a write and writes for a read; and
/// the status byte, which it writes last.
///
/// The header and the status share one page: the header at its start, the status right after it.
/// The domain writes the header's command and sector; the kernel writes only where the page and the
/// data are.
enum VirtioBlockRequest {
    /// The bytes of the header: `le32 type`, `le32 reserved`, `le64 sector`.
    private static let headerByteCount = 16

    /// Where the command lies in the header, 32 bits.
    private static let commandOffset = 0

    /// Where the reserved field lies in the header, 32 bits, zero.
    private static let reservedOffset = 4

    /// Where the sector lies in the header, 64 bits.
    private static let sectorOffset = 8

    /// The bytes of the command and of the reserved field.
    private static let wordByteCount = 4

    /// The bytes of the sector.
    private static let sectorByteCount = 8

    /// Where the status lies in the header's page: right after the header.
    private static let statusOffset = 16

    /// The bytes of the status.
    private static let statusByteCount = 1

    /// What the status holds until the device writes it: no status the device gives, so a request
    /// the device never answered is not taken for done.
    private static let unwrittenStatus: UInt8 = 0xff

    /// `VIRTIO_BLK_S_OK`.
    private static let okStatus: UInt8 = 0

    /// `VIRTIO_BLK_S_UNSUPP`.
    private static let unsupportedStatus: UInt8 = 2

    /// Has `device` do `command` from `sector`, reading into `data` or writing from it, with
    /// `header`'s page for the header and the status; returns how it went, giving `data` back.
    ///
    /// The header's page goes to the device and comes back into `header`. When the request never
    /// reaches the device, or the device is lost, the pages go back to their allowances: `header`
    /// is left empty and the answer gives no buffer. A device that says it wrote less than the data
    /// a read asked for and the status leaves the request ``BlockResult/unavailable``: neither its
    /// status nor the data is to be trusted.
    static func perform(
        _ command: VirtioBlockCommand,
        from sector: UInt64,
        with data: consuming PageBuffer?,
        header: inout PageBuffer?,
        on device: borrowing VirtioDevice
    ) async -> BlockReply {
        guard var page = header.take() else {
            return BlockReply(.unavailable, giving: data)
        }

        write(command, from: sector, into: &page)

        var chain = VirtioChain()
        let headerPart = chain.add(page)
        var dataPart: ChainBuffer?
        chain.deviceReads(headerPart, bytes: 0..<headerByteCount)

        // The data the device reads comes before every segment it writes.
        if command == .write, let buffer = data.take() {
            let byteCount = buffer.byteCount
            let part = chain.add(buffer)
            chain.deviceReads(part, bytes: 0..<byteCount)
            dataPart = part
        }

        var writable = chain.thenDeviceWrites()

        // The device writes the data of a read, then the status: its answer is whole only when it
        // says it wrote both (virtio 1.3, 2.7.8.2).
        var answerByteCount = statusByteCount

        if command == .read, let buffer = data.take() {
            let byteCount = buffer.byteCount
            let part = writable.add(buffer)
            writable.deviceWrites(part, bytes: 0..<byteCount)
            dataPart = part
            answerByteCount += byteCount
        }

        writable.deviceWrites(headerPart, bytes: statusOffset..<statusOffset + statusByteCount)

        do throws(VirtioError) {
            var used = try await device.submit(writable).completion()
            let returnedHeader = used.take(headerPart)
            let status = returnedHeader.withBytes { bytes in bytes[statusOffset] }
            let outcome = used.writtenByteCount >= answerByteCount ? result(of: status) : .unavailable
            header = consume returnedHeader

            guard let dataPart else {
                return BlockReply(outcome, giving: nil)
            }

            return BlockReply(outcome, giving: used.take(dataPart))
        } catch {
            return BlockReply(.unavailable, giving: nil)
        }
    }

    /// What `status`, as the device wrote it, means to a client.
    private static func result(of status: UInt8) -> BlockResult {
        switch status {
        case okStatus:
            .done
        case unsupportedStatus:
            .unsupported
        default:
            // `VIRTIO_BLK_S_IOERR`, 1, or a status the device never wrote.
            .deviceError
        }
    }

    /// Writes the header of `command` from `sector` into the start of `page`, and the unwritten
    /// status after it.
    private static func write(_ command: VirtioBlockCommand, from sector: UInt64, into page: inout PageBuffer) {
        page.withMutableBytes { bytes in
            store(UInt64(command.rawValue), byteCount: wordByteCount, at: commandOffset, in: &bytes)
            store(0, byteCount: wordByteCount, at: reservedOffset, in: &bytes)
            store(sector, byteCount: sectorByteCount, at: sectorOffset, in: &bytes)
            bytes[statusOffset] = unwrittenStatus
        }
    }

    /// Stores the low `byteCount` bytes of `value` at `offset` in `bytes`, least significant first:
    /// the device's fields are little-endian (virtio 1.3, 1.4).
    private static func store(_ value: UInt64, byteCount: Int, at offset: Int, in bytes: inout MutableSpan<UInt8>) {
        for index in 0..<byteCount {
            bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (index * UInt8.bitWidth))
        }
    }
}
