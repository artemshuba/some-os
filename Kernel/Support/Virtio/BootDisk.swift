/// Which block device the system was loaded from, as far as the loader said. Nobody is ever granted that
/// one: it holds the loader and the kernel.
///
/// Neither the device tree nor a virtio device's configuration names a disk, so the kernel cannot tell the
/// boot disk from another by itself.
public enum BootDisk: Equatable, Sendable {
    /// No disk: the emulator put the kernel into memory, and every block device is for the drivers.
    case none

    /// The block device whose registers start at the address.
    case at(PhysicalAddress)

    /// Some disk, and the loader did not say which: any block device may be the one.
    case unnamed

    /// Whether this is the block device whose registers start at `address`.
    public func isDevice(at address: PhysicalAddress) -> Bool {
        self == .at(address)
    }

    /// Whether a block device that is not this one may be granted, once every slot was looked at and the
    /// boot disk was found among them, or not. An address with no block device behind it says nothing about
    /// the disks that are there.
    public func allowsOthers(whenFound isFound: Bool) -> Bool {
        switch self {
        case .none: true
        case .at: isFound
        case .unnamed: false
        }
    }
}
