/// Modern virtio-net without offloads or merged packets (virtio 1.3, 5.1.6.2–4).
/// The device header is local to the driver. Clients receive only Ethernet bytes.
public enum VirtioNetHeader {
    public static let size = 12

    /// A marker in the little-endian num_buffers field distinguishes a missing write
    /// on QEMU's non-mergeable path from an explicit zero. Never accept a second buffer.
    public static func prepareReceive(_ bytes: inout MutableSpan<UInt8>) {
        bytes[10] = 0xa5
        bytes[11] = 0x5a
    }

    public static func untouchedCount(_ bytes: Span<UInt8>) -> Bool {
        bytes.count >= size && bytes[10] == 0xa5 && bytes[11] == 0x5a
    }

    /// Only fields valid in this profile are read. Check the reported length before subtraction.
    public static func length(_ bytes: Span<UInt8>, written: Int) -> Int? {
        guard written >= size, written <= bytes.count,
            EthernetFrame.fits(offset: size, length: written - size, capacity: bytes.count),
            bytes[0] == 0, bytes[1] == 0,
            (bytes[10] == 1 && bytes[11] == 0) || untouchedCount(bytes)
        else { return nil }

        return written - size
    }

    /// The destination is a newly zeroed message page. Do not copy padding beyond used.len.
    public static func deliver(_ source: Span<UInt8>, length: Int, into bytes: inout MutableSpan<UInt8>) {
        for index in 0..<length { bytes[index] = source[size + index] }
    }

    /// Publish exactly the initialized prefix returned here, including num_buffers = 0.
    public static func transmit(
        _ source: Span<UInt8>, offset: Int, length: Int, into bytes: inout MutableSpan<UInt8>
    ) -> Int? {
        guard EthernetFrame.fits(offset: offset, length: length, capacity: source.count),
            bytes.count >= size + length
        else { return nil }

        for index in 0..<size { bytes[index] = 0 }
        for index in 0..<length { bytes[size + index] = source[offset + index] }

        return size + length
    }
}
