/// The single-segment, untagged network profile (virtio 1.3, 5.1.2 and 5.1.6).
/// ChainLayout has already checked each segment against its backing page.
public enum NetworkLayout {
    /// VIRTIO_NET_F_MAC (virtio 1.3, 5.1.3). The profile has no fallback address.
    public static let macBit: UInt64 = 1 << 5

    /// A generation change invalidates all six bytes, even if only one of them changed.
    public static func address(
        offered: UInt64, attempts: Int, generation: () -> UInt32, read: (Int) -> UInt8
    ) -> UInt64? {
        guard offered & macBit != 0, attempts > 0 else { return nil }

        for _ in 0..<attempts {
            let before = generation()
            var value: UInt64 = 0

            for offset in 0..<6 {
                value = (value << 8) | UInt64(read(offset))
            }

            if before == generation() { return value }
        }

        return nil
    }

    public static func accepts(
        receiving: Bool, segments: [ChainSegment], bufferCount: Int, pageBytes: Int
    ) -> Bool {
        guard bufferCount == 1, segments.count == 1, let segment = segments.first,
            segment.buffer == 0, segment.deviceWrites == receiving, segment.offset == 0
        else { return false }

        // Expose the full page on receive so clamping a bad used length cannot mask an oversize frame.
        return receiving ? segment.byteCount == pageBytes : (26...1526).contains(segment.byteCount)
    }
}
