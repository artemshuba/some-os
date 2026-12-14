import SwiftOS

/// What the disk is, as its device says: how many sectors it has, whether it may be written, and
/// whether it keeps a write cache a flush empties (virtio 1.3, 5.2.3 and 5.2.4).
struct DiskGeometry {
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

    /// How many sectors the disk has.
    let sectorCount: UInt64

    /// Whether the device refuses writes.
    let isReadOnly: Bool

    /// Whether the device takes flush requests. Without them, a write the device answered is
    /// durable already, so a flush has nothing to do (virtio 1.3, 5.2.6.2).
    let flushes: Bool

    /// The geometry `device` reports, read from its configuration and its agreed features.
    ///
    /// - Throws: ``VirtioError`` when the kernel could not read them.
    init(of device: borrowing VirtioDevice) throws(VirtioError) {
        let features = try device.features()
        sectorCount = try device.configuration(at: Self.capacityOffset, as: UInt64.self)
        isReadOnly = features.contains(Self.readOnlyFeature)
        flushes = features.contains(Self.flushFeature)
    }

    /// Whether `sectorCount` sectors from `sector` lie on the disk.
    func holds(_ sectorCount: UInt64, from sector: UInt64) -> Bool {
        sector <= self.sectorCount && sectorCount <= self.sectorCount - sector
    }
}
