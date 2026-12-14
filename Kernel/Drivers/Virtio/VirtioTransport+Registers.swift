// The registers of the virtio MMIO transport, version 2, and what their bits mean (virtio 1.3,
// 4.2.2, Table 4.1). Every one is 32 bits wide, little-endian, and read or written with one aligned
// 32-bit access (4.2.2.2); a register the table marks R is only read, one marked W only written.
extension VirtioTransport {
    /// A number a register holds: the magic value, the version, a queue's maximum size.
    struct Number: Equatable, RegisterValue {
        let rawValue: UInt32
    }

    /// Which 32 feature bits `DeviceFeatures` or `DriverFeatures` reach next, or which queue the
    /// queue registers and `QueueNotify` name.
    struct Selector: RegisterValue {
        /// Feature bits 0 to 31, or queue 0.
        static let first = Selector(rawValue: 0)

        /// Feature bits 32 to 63.
        static let second = Selector(rawValue: 1)

        let rawValue: UInt32
    }

    /// 32 feature bits, which `Selector` chose (virtio 1.3, 2.2 and 6.1).
    struct FeatureWord: RegisterValue {
        let rawValue: UInt32
    }

    /// The size of the selected queue, in descriptors, as the driver makes it.
    struct QueueSize: RegisterValue {
        let rawValue: UInt32
    }

    /// Whether the selected queue is live: `QueueReady`.
    struct Readiness: Equatable, RegisterValue {
        /// The device may not touch the queue.
        static let notReady = Readiness(rawValue: 0)

        /// The device may process the queue's requests.
        static let ready = Readiness(rawValue: 1)

        let rawValue: UInt32
    }

    /// The lower or upper 32 bits of one of a queue's 64-bit physical addresses.
    struct AddressHalf: RegisterValue {
        let rawValue: UInt32
    }

    /// `ConfigGeneration`: a version of the device's configuration, which changes when a field
    /// does (virtio 1.3, 2.5 and 4.2.2).
    struct Generation: Equatable, RegisterValue {
        let rawValue: UInt32
    }

    /// 32 bits of the device's configuration, at an offset 4 bytes aligned.
    struct ConfigurationWord: RegisterValue {
        let rawValue: UInt32
    }

    /// The device status field (virtio 1.3, 2.1).
    struct Status: OptionSet, RegisterValue {
        /// `ACKNOWLEDGE`: the driver has found the device and recognized it.
        static let acknowledge = Status(rawValue: 1)

        /// `DRIVER`: the driver knows how to drive it.
        static let driver = Status(rawValue: 2)

        /// `DRIVER_OK`: the driver is set up, and the device is live.
        static let driverOK = Status(rawValue: 4)

        /// `FEATURES_OK`: the driver has accepted its features, and the device agrees.
        static let featuresOK = Status(rawValue: 8)

        /// `FAILED`: the driver has given up on the device.
        static let failed = Status(rawValue: 128)

        let rawValue: UInt32
    }

    /// Why the device's interrupt is asserted: `InterruptStatus`, and the causes served, written to
    /// `InterruptACK` (virtio 1.3, 4.2.2).
    struct InterruptCauses: OptionSet, RegisterValue {
        /// Bit 0: the device has used a buffer in at least one queue.
        static let usedBuffer = InterruptCauses(rawValue: 1 << 0)

        /// Bit 1: the device's configuration has changed.
        static let configurationChange = InterruptCauses(rawValue: 1 << 1)

        let rawValue: UInt32
    }

    // MARK: - Register layout

    /// `MagicValue`, R: `0x74726976`, "virt" in little-endian order.
    static let magicValueOffset: UInt64 = 0x000

    /// `Version`, R: 2 for the modern transport this driver follows.
    static let versionOffset: UInt64 = 0x004

    /// `DeviceID`, R: what the device is.
    static let deviceIDOffset: UInt64 = 0x008

    /// `DeviceFeatures`, R: the 32 feature bits `DeviceFeaturesSel` chose.
    static let deviceFeaturesOffset: UInt64 = 0x010

    /// `DeviceFeaturesSel`, W.
    static let deviceFeaturesSelectOffset: UInt64 = 0x014

    /// `DriverFeatures`, W: the 32 feature bits `DriverFeaturesSel` chose.
    static let driverFeaturesOffset: UInt64 = 0x020

    /// `DriverFeaturesSel`, W.
    static let driverFeaturesSelectOffset: UInt64 = 0x024

    /// `QueueSel`, W: the queue the queue registers below apply to.
    static let queueSelectOffset: UInt64 = 0x030

    /// `QueueSizeMax`, R: the most descriptors the selected queue takes; 0 when it is not there.
    static let queueSizeMaximumOffset: UInt64 = 0x034

    /// `QueueSize`, W.
    static let queueSizeOffset: UInt64 = 0x038

    /// `QueueReady`, RW.
    static let queueReadyOffset: UInt64 = 0x044

    /// `QueueNotify`, W: the index of a queue with new buffers.
    static let queueNotifyOffset: UInt64 = 0x050

    /// `InterruptStatus`, R.
    static let interruptStatusOffset: UInt64 = 0x060

    /// `InterruptACK`, W.
    static let interruptAcknowledgeOffset: UInt64 = 0x064

    /// `Status`, RW: writing zero resets the device.
    static let statusOffset: UInt64 = 0x070

    /// `ConfigGeneration`, R.
    static let configurationGenerationOffset: UInt64 = 0x0fc

    /// `QueueDescLow`, W; `QueueDescHigh`, W, at 4 bytes more.
    static let queueDescriptorAreaOffset: UInt64 = 0x080

    /// `QueueDriverLow`, W; `QueueDriverHigh`, W, at 4 bytes more.
    static let queueDriverAreaOffset: UInt64 = 0x090

    /// `QueueDeviceLow`, W; `QueueDeviceHigh`, W, at 4 bytes more.
    static let queueDeviceAreaOffset: UInt64 = 0x0a0

    /// How far a 64-bit address's upper half lies from its lower half.
    static let upperHalfOffset: UInt64 = 4

    /// The size of the control registers in bytes: the device-specific configuration space starts
    /// at `0x100`. A slot's window must hold them all.
    static let controlRegistersByteCount: UInt64 = 0x100

    // MARK: - Values

    /// What `MagicValue` reads on every virtio device.
    static let magicValue = Number(rawValue: 0x7472_6976)

    /// What `Version` reads on a device of the modern transport (4.2.2.1).
    static let modernVersion = Number(rawValue: 2)
}
