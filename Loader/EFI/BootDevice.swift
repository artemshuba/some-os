/// The device the firmware read this loader from, UEFI 2.11 §§9.1 and 10.2.
/// - Context: Early boot, before the final memory map.
enum BootDevice {
    /// EFI_LOADED_IMAGE_PROTOCOL and EFI_DEVICE_PATH_PROTOCOL, each as two little-endian words.
    private static let loadedImage: (UInt, UInt) = (0x11d2_9562_5b1b_31a1, 0x3b72_69c9_a000_3f8e)
    private static let devicePath: (UInt, UInt) = (0x11d2_6d3f_0957_6e91, 0x3b72_69c9_a000_398e)

    /// Where the loaded image names its device, `DeviceHandle`.
    private static let deviceHandleOffset = 24

    /// The address of the boot device's virtio-mmio transport. Nil for a device behind anything else, and
    /// for a path the loader cannot read: the kernel then knows that it was not told.
    static func transportAddress(_ firmware: Firmware) -> UInt64? {
        guard let loaded = firmware.interface(on: firmware.image, guid: loadedImage),
            let path = firmware.interface(on: Firmware.word(loaded, deviceHandleOffset), guid: devicePath)
        else { return nil }

        // Every node has a header. This one's says whether the bytes after it are the node's.
        let isLongEnough = Firmware.withBytes(at: path, count: DevicePathNode.headerByteCount) {
            DevicePathNode.hasTransportLength($0)
        }
        guard isLongEnough == true else { return nil }

        return Firmware.withBytes(at: path, count: DevicePathNode.transportByteCount) {
            DevicePathNode.transportAddress(in: $0)
        } ?? nil
    }
}
