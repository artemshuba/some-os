import Arch
import Drivers
import Support

/// The boot's search for the virtio devices whose drivers are typed domains: one pass over every
/// virtio slot the device tree describes, then the virtio line, where each device sits.
///
/// - Context: Early boot.
enum VirtioDiscovery {
    /// The start of the virtio line, which says where each virtio device the kernel drives sits:
    /// `virtio: entropy at 0x000000000a003e00, block at …, gpu at …`, `VIRTIO_LINE` in the
    /// Makefile. With a firmware loader it ends with the boot disk, which is in no other place of it.
    private static let lineStart: StaticString = "virtio: "

    /// Every virtio device the kernel drives, found in one pass over the virtio slots of `devices`,
    /// their registers mapped into `memory`; writes the virtio line. The disk the system was loaded from,
    /// `bootDisk`, is not among them. Panics when a slot cannot be taken.
    static func discover(
        in devices: inout DeviceInventory<DeviceTreeBlob>,
        mappingInto memory: inout KernelMemory,
        loadedFrom bootDisk: BootDisk,
        writingTo console: inout Console
    ) -> VirtioInventory {
        let virtio: VirtioInventory

        do {
            virtio = try VirtioInventory(discoveredIn: &devices, mappingInto: &memory, loadedFrom: bootDisk)
        } catch {
            panic(error.reason)
        }

        // Before the heap starts: no array of the types, one call for each.
        console.writeDiagnostic(lineStart)
        write(.entropy, of: virtio, to: &console)
        console.write(", ")
        write(.block, of: virtio, to: &console)
        console.write(", ")
        write(.gpu, of: virtio, to: &console)

        if bootDisk != .none {
            console.write(", boot disk at ")
            write(virtio.bootDiskAddress, to: &console)
        }

        console.write("\n")
        return virtio
    }

    /// The virtio device of `type` from `virtio`, for the domain that drives it; panics when the
    /// machine has none.
    static func take(_ type: VirtioDeviceType, from virtio: inout VirtioInventory) -> VirtioDomainDevice {
        do {
            return try virtio.take(type)
        } catch {
            panic(error.reason)
        }
    }

    /// Writes where the device of `type` in `virtio` sits, after its name, or that there is none.
    private static func write(_ type: VirtioDeviceType, of virtio: borrowing VirtioInventory, to console: inout Console)
    {
        console.write(type.name)
        console.write(" at ")
        write(virtio.address(of: type), to: &console)
    }

    /// Writes `address`, or that there is none.
    private static func write(_ address: PhysicalAddress?, to console: inout Console) {
        if let address {
            console.write(hex: address.rawValue)
        } else {
            console.write("none")
        }
    }
}
