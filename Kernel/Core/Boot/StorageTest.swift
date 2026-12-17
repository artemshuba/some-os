import Drivers
import Support

/// A focused direct boot over the real block device. Both paths use the normal scheduler,
/// domain services and device grants. The firmware kernel never selects a test.
///
/// - Context: Boot thread, after all cores have started.
enum StorageTest {
    /// Run the storage clients alone. The scribe must never write to a disk under a refusal test.
    case storage

    /// Keep the kernel's disk demonstration, including the scribe or a specialized storage client.
    case disk

    /// Selects a test only for one complete, unambiguous command line.
    init?() {
        guard let arguments = readDeviceTree().bootArguments else { return nil }

        if arguments.isString("test=storage") {
            self = .storage
        } else if arguments.isString("test=disk") {
            self = .disk
        } else {
            return nil
        }
    }

    /// The rounds check the device reset and page accounts. Check the shared resources here.
    func run(over block: consuming VirtioDomainDevice, writingTo console: inout Drivers.Console) {
        let slots = DomainRegistry.openSlotCount
        let buffers = KernelHeap.bufferPagesInUse
        let returned: Bool

        switch self {
        case .storage:
            returned = StorageDemonstration.run(over: VirtioPort(block), writingTo: &console)
        case .disk:
            returned = DiskDemonstration.run(over: block, writingTo: &console)
        }

        guard returned, DomainRegistry.everyLineIsAtRest, KernelHeap.bufferPagesInUse == buffers,
            DomainRegistry.openSlotCount == slots
        else {
            panic("storage test retained driver resources")
        }

        console.writeDiagnostic("storage test: disk reset, buffers, slots and interrupt lines returned\n")
    }
}
