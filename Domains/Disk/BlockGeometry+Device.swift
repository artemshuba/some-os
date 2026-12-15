import Block
import SwiftOS

/// Reading a disk's geometry from its virtio block device (virtio 1.3, 5.2.3 and 5.2.4).
extension BlockGeometry {
    /// Where `capacity` lies in the block device's configuration: its first field, 64 bits, in
    /// sectors of 512 bytes (virtio 1.3, 5.2.4).
    private static let capacityOffset = 0

    /// `VIRTIO_BLK_F_RO`: the device is read-only (virtio 1.3, 5.2.3).
    private static var readOnlyFeature: NegotiatedFeatures {
        NegotiatedFeatures(rawValue: 1 << 5)
    }

    /// `VIRTIO_BLK_F_FLUSH`: the device takes flush requests (virtio 1.3, 5.2.3).
    private static var flushFeature: NegotiatedFeatures {
        NegotiatedFeatures(rawValue: 1 << 9)
    }

    /// The geometry `device` reports, read from its configuration and its agreed features.
    ///
    /// The kernel agrees to flushes whenever the device offers them, so a device without them never did.
    /// Such a one may answer a write and lose it: only one that offers them has to keep what it answered
    /// when they are not agreed (virtio 1.3, 5.2.6.2).
    ///
    /// - Throws: ``VirtioError`` when the kernel could not read them.
    init(of device: borrowing VirtioDevice) throws(VirtioError) {
        let features = try device.features()

        self.init(
            sectorCount: try device.configuration(at: Self.capacityOffset, as: UInt64.self),
            isReadOnly: features.contains(Self.readOnlyFeature), flushes: features.contains(Self.flushFeature))
    }
}
