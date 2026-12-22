import Support

/// Independent keyboard and pointer capabilities of a virtio-input port.
public enum InputKind {
    case keyboard
    case mouse
    case tablet(ClosedRange<Int32>, ClosedRange<Int32>)
}

/// One claimed pointer, including the calibration read from this port.
@frozen
public struct PointerPort: ~Copyable {
    public let device: VirtioDomainDevice
    public let kind: InputKind
}

/// The virtio devices behind the machine's virtio MMIO slots, found in one pass: the first of each
/// type the kernel drives.
///
/// The device tree describes each slot the same way, empty or not (`compatible "virtio,mmio"`, QEMU
/// 11.1.4's `virt` has 32), so which slot holds which device is read from the slots themselves. The
/// inventory claims every slot once, keeps each device the kernel drives and drops the rest, so no
/// device is lost to the search for another, whatever order the slots are in.
///
/// The disk the system was loaded from is never kept: no driver can be given it (``BootDisk``).
///
/// - Context: Early boot.
public struct VirtioInventory: ~Copyable {
    /// The name every virtio MMIO slot is compatible with.
    private static let compatibleName: StaticString = "virtio,mmio"

    /// Which of a slot's `reg` entries holds its registers: its only one.
    private static let registersEntry = 0

    /// Which of a slot's `interrupts` entries is its line: its only one.
    private static let interruptEntry = 0

    /// Where the disk the system was loaded from sits, once found.
    public private(set) var bootDiskAddress: PhysicalAddress?

    /// The first modern network interface.
    private var network: VirtioDomainDevice?

    private var networkAddress: PhysicalAddress?

    /// The block device, until it is taken.
    private var block: VirtioDomainDevice?

    /// The entropy device, until it is taken.
    private var entropy: VirtioDomainDevice?

    /// The GPU device, until it is taken.
    private var gpu: VirtioDomainDevice?

    /// The first input device that advertises keyboard keys.
    private var keyboard: VirtioDomainDevice?

    private var pointer: PointerPort?

    /// Transfers the optional pointer independently of the keyboard.
    public mutating func takePointer() -> PointerPort? { pointer.take() }

    /// The keyboard's address, retained when the device is taken.
    private var keyboardAddress: PhysicalAddress?

    /// Where the block device sits, once found; kept after it is taken.
    private var blockAddress: PhysicalAddress?

    /// Where the entropy device sits, once found; kept after it is taken.
    private var entropyAddress: PhysicalAddress?

    /// Where the GPU device sits, once found; kept after it is taken.
    private var gpuAddress: PhysicalAddress?

    /// Claims every virtio slot of `inventory`, its registers mapped into `memory`, and keeps the
    /// first device of each type the kernel drives. Of the block devices it keeps the first that is not
    /// `bootDisk`, and none unless `bootDisk` says enough to tell it from the others.
    ///
    /// - Throws: ``DiscoveryError`` when a slot's registers or line cannot be taken, or its window is
    ///   too small for the transport's registers.
    public init<Source: ByteSource, Mapper: DeviceMemoryMapper & ~Copyable>(
        discoveredIn inventory: inout DeviceInventory<Source>,
        mappingInto memory: inout Mapper,
        loadedFrom bootDisk: BootDisk
    ) throws(DiscoveryError) {
        network = nil
        networkAddress = nil
        block = nil
        entropy = nil
        gpu = nil
        pointer = nil
        keyboard = nil
        keyboardAddress = nil
        blockAddress = nil
        bootDiskAddress = nil
        entropyAddress = nil
        gpuAddress = nil

        while var slot = try Self.claimNext(in: &inventory) {
            let registers = try slot.takeRegisters(Self.registersEntry, mappingInto: &memory)

            guard registers.byteCount >= VirtioTransport.controlRegistersByteCount else {
                throw .registers(
                    .regionTooSmall(
                        requiredByteCount: VirtioTransport.controlRegistersByteCount,
                        actualByteCount: registers.byteCount))
            }

            // An empty slot and a legacy device are left.
            guard let type = VirtioTransport.deviceType(behind: registers) else {
                continue
            }

            let address = registers.addresses.lowerBound
            let transport = VirtioTransport(registers, of: type)
            #if EFI_KERNEL
                // Firmware can leave a live queue in any device, one that nobody will drive as well. Wait for
                // status zero before its memory is used again and interrupts are enabled.
                transport.reset()
            #endif

            if type == .block, bootDisk.isDevice(at: address) {
                bootDiskAddress = address
                continue
            }

            // So are a type no domain drives and a second of a type.
            guard isWanted(type) else {
                continue
            }

            let device = VirtioDomainDevice(
                transport: transport, line: try slot.takeInterrupt(Self.interruptEntry), address: address)
            if type == .input {
                #if !EFI_KERNEL
                    device.transport.reset()
                #endif
                guard let kind = device.transport.inputKind() else { continue }
                if case .keyboard = kind {
                    guard keyboardAddress == nil else { continue }
                } else {
                    if pointer == nil { pointer = PointerPort(device: device, kind: kind) }
                    continue
                }
            }
            keep(device, as: type)
        }

        if !bootDisk.allowsOthers(whenFound: bootDiskAddress != nil) {
            block = nil
            blockAddress = nil
        }
    }

    /// Where the device of `type` sits; nil when the machine has none.
    public func address(of type: VirtioDeviceType) -> PhysicalAddress? {
        switch type {
        case .network: networkAddress
        case .block: blockAddress
        case .entropy: entropyAddress
        case .gpu: gpuAddress
        case .input: keyboardAddress
        default: nil
        }
    }

    /// Takes the device of `type` for the domain that drives it.
    ///
    /// - Throws: ``DiscoveryError/noSuchDevice`` when the machine has none, or it was taken.
    public mutating func take(_ type: VirtioDeviceType) throws(DiscoveryError) -> VirtioDomainDevice {
        let device: VirtioDomainDevice?

        switch type {
        case .network: device = network.take()
        case .block: device = block.take()
        case .entropy: device = entropy.take()
        case .gpu: device = gpu.take()
        case .input: device = keyboard.take()
        default: device = nil
        }

        guard let device else {
            throw .noSuchDevice
        }

        return device
    }

    /// The next virtio slot not claimed yet; nil once every one is.
    private static func claimNext<Source: ByteSource>(
        in inventory: inout DeviceInventory<Source>
    ) throws(DiscoveryError) -> Device<Source>? {
        do {
            return try inventory.claim(compatibleWith: compatibleName)
        } catch {
            guard case .noSuchDevice = error else {
                throw error
            }

            return nil
        }
    }

    /// Whether the kernel drives a device of `type` and has none of it yet.
    private func isWanted(_ type: VirtioDeviceType) -> Bool {
        switch type {
        #if GRAPHICS_DEMO
            case .input: keyboardAddress == nil || pointer == nil
        #elseif EFI_KERNEL
            case .input: keyboardAddress == nil
        #endif
        case .network, .block, .entropy, .gpu: address(of: type) == nil
        default: false
        }
    }

    /// Keeps `device` as the device of `type`, which ``isWanted(_:)`` said it lacks.
    private mutating func keep(_ device: consuming VirtioDomainDevice, as type: VirtioDeviceType) {
        switch type {
        case .network:
            networkAddress = device.address
            network = consume device
        case .block:
            blockAddress = device.address
            block = consume device
        case .entropy:
            entropyAddress = device.address
            entropy = consume device
        case .input:
            keyboardAddress = device.address
            keyboard = consume device
        case .gpu:
            gpuAddress = device.address
            gpu = consume device
        default:
            preconditionFailure("only supported devices enter the inventory")
        }
    }
}
