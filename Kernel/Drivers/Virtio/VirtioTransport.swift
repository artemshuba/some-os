import Support

/// The virtio MMIO transport of one device, version 2 (virtio 1.3, 4.2): the device's control
/// registers, and the steps that reset it, set it up and tell it of new buffers.
///
/// The kernel keeps it, and with it every register that takes a physical address: a driver domain
/// never writes an address the device will read. A NIC uses a receive/transmit pair (5.1.2).
/// Other drivers use only queue zero.
/// It accepts the features its device's type lists (``VirtioDeviceType/acceptedFeatures``).
///
/// - Context: Thread. The kernel serializes its callers.
public struct VirtioTransport: ~Copyable {
    /// One independent ring page per queue. No control queue or extra pairs (virtio 1.3, 5.1.2).
    public var queueCount: Int { type == .network ? 2 : 1 }

    /// What the device is, as its `DeviceID` said when it was found.
    public let type: VirtioDeviceType

    /// The most times ``readConfiguration(at:wordCount:)`` reads a field before it gives up on a
    /// device whose configuration keeps changing.
    private static let configurationAttempts = 16

    /// The bytes of one configuration access: a field of 32 or 64 bits is read 32 bits at a time,
    /// aligned (virtio 1.3, 4.2.2.2).
    private static let configurationWordByteCount: UInt64 = 4

    /// The device's registers: its control registers, and its configuration space after them.
    private let registers: MMIORegion

    /// How many bytes of the device's configuration its window holds, from offset 0.
    public var configurationByteCount: UInt64 {
        registers.byteCount - Self.controlRegistersByteCount
    }

    /// Whether the device is reset: its status reads zero (virtio 1.3, 2.1).
    public var isReset: Bool {
        status.load().isEmpty
    }

    private var status: Register<Status> {
        registers.register(at: Self.statusOffset)
    }

    private var deviceFeatures: ReadOnlyRegister<FeatureWord> {
        registers.readOnlyRegister(at: Self.deviceFeaturesOffset)
    }

    private var deviceFeaturesSelect: WriteOnlyRegister<Selector> {
        registers.writeOnlyRegister(at: Self.deviceFeaturesSelectOffset)
    }

    private var driverFeatures: WriteOnlyRegister<FeatureWord> {
        registers.writeOnlyRegister(at: Self.driverFeaturesOffset)
    }

    private var driverFeaturesSelect: WriteOnlyRegister<Selector> {
        registers.writeOnlyRegister(at: Self.driverFeaturesSelectOffset)
    }

    private var configurationGeneration: ReadOnlyRegister<Generation> {
        registers.readOnlyRegister(at: Self.configurationGenerationOffset)
    }

    private var queueSelect: WriteOnlyRegister<Selector> {
        registers.writeOnlyRegister(at: Self.queueSelectOffset)
    }

    private var queueSizeMaximumRegister: ReadOnlyRegister<Number> {
        registers.readOnlyRegister(at: Self.queueSizeMaximumOffset)
    }

    private var queueSize: WriteOnlyRegister<QueueSize> {
        registers.writeOnlyRegister(at: Self.queueSizeOffset)
    }

    private var queueReady: Register<Readiness> {
        registers.register(at: Self.queueReadyOffset)
    }

    private var queueNotify: WriteOnlyRegister<Selector> {
        registers.writeOnlyRegister(at: Self.queueNotifyOffset)
    }

    private var interruptStatus: ReadOnlyRegister<InterruptCauses> {
        registers.readOnlyRegister(at: Self.interruptStatusOffset)
    }

    private var interruptAcknowledge: WriteOnlyRegister<InterruptCauses> {
        registers.writeOnlyRegister(at: Self.interruptAcknowledgeOffset)
    }

    /// The transport over `registers`, which the probe found to be a modern virtio device's of
    /// `type` and to hold every control register.
    init(_ registers: consuming MMIORegion, of type: VirtioDeviceType) {
        self.registers = registers
        self.type = type
    }

    /// Resets the device: writes zero to its status, and waits until it reads zero (virtio 1.3,
    /// 4.2.2). From then on the device touches no queue and no buffer, until it is set up again.
    public func reset() {
        status.store([])

        while !isReset {}
    }

    /// Resets the device and sets up its queues over contiguous pages. Reuse their storage
    /// across resets. Queue discovery follows feature negotiation (virtio 1.3, 3.1.1 step 7 and
    /// 4.2.3.2).
    ///
    /// It accepts what the device offers of its type's features, `VIRTIO_F_VERSION_1` always among
    /// them. So the rings are split, a notification carries only the queue's index, and the device
    /// reaches memory at the physical addresses the kernel writes, as the CPU does (virtio 1.3,
    /// 6.1).
    ///
    /// - Important: The caller reserves the identity-mapped RAM pages at `base` for all queues
    ///   until the device has completed its next reset.
    /// - Throws: ``VirtioSetupError`` after reset if any step failed.
    public func bringUp(
        ringsAt base: UInt, pageCount: Int, queues: inout [SplitQueue]
    ) throws(VirtioSetupError) -> VirtioFeatures {
        precondition(queues.count <= queueCount)
        reset()
        status.store(.acknowledge)
        status.store([.acknowledge, .driver])

        let features: VirtioFeatures

        do throws(VirtioSetupError) {
            features = try negotiateFeatures()
            for index in 0..<queueCount {
                guard index < pageCount else { throw .noRings }
                let address = base + UInt(index * SplitQueue.ringsByteCount)
                try setUpQueue(index, ringsAt: address, queues: &queues)
            }
        } catch {
            status.store(status.load().union(.failed))
            reset()
            throw error
        }

        status.store([.acknowledge, .driver, .featuresOK, .driverOK])
        return features
    }

    /// Virtio 1.3 §5.8.4, virtio_input_config and virtio_input_absinfo.
    private enum InputConfig {
        static let subselect: UInt64 = 1
        static let size: UInt64 = 2
        static let data: UInt64 = 8
        static let bitmapBytes: UInt8 = 128
        static let eventBits: UInt8 = 0x11
        static let axisInfo: UInt8 = 0x12
        static let axisBytes: UInt64 = 20

        // Linux include/uapi/linux/input-event-codes.h. REL and ABS use the same XY indices.
        static let key: UInt8 = 1
        static let relative: UInt8 = 2
        static let absolute: UInt8 = 3
        static let x: UInt8 = 0
        static let y: UInt8 = 1
        static let left: UInt64 = 0x110
        static let enter = 28
        static let a = 30
        static let space = 57
    }

    /// Probe a reset port before queue assignment (virtio 1.3, 5.8.4–5).
    func inputKind() -> InputKind? {
        guard type == .input, configurationByteCount >= InputConfig.data else { return nil }
        status.store(.acknowledge)
        status.store([.acknowledge, .driver])
        defer { reset() }
        guard (try? negotiateFeatures()) != nil else { return nil }

        let selector = InputConfig.eventBits
        let byte = InputConfig.left / 8
        let mask: UInt64 = 1 << (InputConfig.left % 8)
        let xy: UInt64 = (1 << InputConfig.x) | (1 << InputConfig.y)
        if let buttons = inputField(selector, InputConfig.key, bytes: byte + 1, at: byte), buttons & mask != 0 {
            if let axes = inputField(selector, InputConfig.absolute, bytes: 1), axes & xy == xy,
                let x = axis(InputConfig.x), let y = axis(InputConfig.y)
            {
                return .tablet(x, y)
            }
            if let axes = inputField(selector, InputConfig.relative, bytes: 1), axes & xy == xy { return .mouse }
        }

        let keys: UInt64 = (1 << InputConfig.enter) | (1 << InputConfig.a) | (1 << InputConfig.space)
        let bytes = UInt64(InputConfig.space / 8 + 1)
        guard let bits = inputField(selector, InputConfig.key, bytes: bytes), bits & keys == keys else { return nil }
        return .keyboard
    }

    private func axis(_ code: UInt8) -> ClosedRange<Int32>? {
        guard let limits = inputField(InputConfig.axisInfo, code, bytes: InputConfig.axisBytes) else { return nil }
        let low = Int32(truncatingIfNeeded: limits)
        let high = Int32(truncatingIfNeeded: limits >> UInt32.bitWidth)
        return low < high ? low...high : nil
    }

    /// The selector and subselector must both be written before sampling size or data.
    private func inputField(_ select: UInt8, _ sub: UInt8, bytes: UInt64, at offset: UInt64 = 0) -> UInt64? {
        let base = Self.controlRegistersByteCount
        guard configurationByteCount >= InputConfig.data + bytes else { return nil }
        for _ in 0..<Self.configurationAttempts {
            registers.storeByte(select, at: base)
            registers.storeByte(sub, at: base + InputConfig.subselect)
            let before = configurationGeneration.load()
            let size = registers.loadByte(at: base + InputConfig.size)
            let valid = UInt64(size) >= bytes && size <= InputConfig.bitmapBytes
            var value: UInt64 = 0
            if valid {
                for i in 0..<min(bytes - offset, 8) {
                    let byte = registers.loadByte(at: base + InputConfig.data + offset + i)
                    value |= UInt64(byte) << (8 * i)
                }
            }
            if configurationGeneration.load() == before { return valid ? value : nil }
        }
        return nil
    }

    /// Reads the configuration field of `wordCount` 32-bit words, 1 or 2, at `offset` bytes into
    /// the device's configuration, little-endian (virtio 1.3, 2.5); nil when the device changed it
    /// at every one of ``configurationAttempts`` reads.
    ///
    /// Reads `ConfigGeneration` before and after the words, and again while the two differ, so a
    /// 64-bit field is never half old and half new (virtio 1.3, 2.5.1).
    ///
    /// - Important: Traps when the field is not 4 bytes aligned or does not lie wholly inside the
    ///   window: the caller checks a domain's offset first.
    public func readConfiguration(at offset: UInt64, wordCount: Int) -> UInt64? {
        let byteCount = UInt64(wordCount) * Self.configurationWordByteCount
        precondition(wordCount == 1 || wordCount == 2, "a configuration field is 32 or 64 bits")
        precondition(
            offset % Self.configurationWordByteCount == 0 && offset <= configurationByteCount
                && byteCount <= configurationByteCount - offset,
            "a configuration field must lie inside the window, aligned to 4 bytes")

        for _ in 0..<Self.configurationAttempts {
            let before = configurationGeneration.load()
            var value: UInt64 = 0

            for word in 0..<UInt64(wordCount) {
                let at = Self.controlRegistersByteCount + offset + word * Self.configurationWordByteCount
                let bits = registers.readOnlyRegister(at: at, as: ConfigurationWord.self).load().rawValue
                value |= UInt64(bits) << (word * UInt64(UInt32.bitWidth))
            }

            if configurationGeneration.load() == before {
                return value
            }
        }

        return nil
    }

    /// Tells the device that its queue has new buffers (virtio 1.3, 4.2.3.3). The caller has
    /// published them, with the barrier the rings need, before.
    public func notify(_ index: Int) {
        queueNotify.store(Selector(rawValue: UInt32(index)))
    }

    /// Six octets in wire order, packed most significant first (virtio 1.3, 2.5 and 5.1.4).
    public func networkAddress(features: VirtioFeatures) -> UInt64? {
        guard type == .network, configurationByteCount >= 6 else { return nil }
        return NetworkLayout.address(
            offered: features.rawValue, attempts: Self.configurationAttempts,
            generation: { configurationGeneration.load().rawValue },
            read: { registers.loadByte(at: Self.controlRegistersByteCount + UInt64($0)) })
    }

    /// Acknowledges every cause of the device's interrupt, so that its line falls, and a later cause
    /// raises it again (virtio 1.3, 4.2.3.4.1).
    public func acknowledgeInterrupt() {
        let causes = interruptStatus.load().intersection([.usedBuffer, .configurationChange])

        if !causes.isEmpty {
            interruptAcknowledge.store(causes)
        }
    }

    /// What the device behind `registers` is; nil when it is no virtio device, or one of the legacy
    /// transport, which a driver of the modern one ignores (virtio 1.3, 4.2.2.2). The registers must
    /// hold every control register.
    ///
    /// Reads `MagicValue` and `Version`, then `DeviceID`, and no other register (virtio 1.3,
    /// 4.2.3.1.1): a slot with no device behind it reads as ``VirtioDeviceType/none``.
    static func deviceType(behind registers: borrowing MMIORegion) -> VirtioDeviceType? {
        let magic: ReadOnlyRegister<Number> = registers.readOnlyRegister(at: magicValueOffset)
        let version: ReadOnlyRegister<Number> = registers.readOnlyRegister(at: versionOffset)
        let deviceID: ReadOnlyRegister<VirtioDeviceType> = registers.readOnlyRegister(at: deviceIDOffset)

        guard magic.load() == magicValue, version.load() == modernVersion else {
            return nil
        }

        return deviceID.load()
    }

    /// Steps 4 to 6 of virtio 1.3, 3.1.1: reads the features the device offers, accepts those of
    /// its type's it offers, `VIRTIO_F_VERSION_1` among them, then checks that the device agrees;
    /// returns what it accepted.
    private func negotiateFeatures() throws(VirtioSetupError) -> VirtioFeatures {
        deviceFeaturesSelect.store(.first)
        let lower = UInt64(deviceFeatures.load().rawValue)
        deviceFeaturesSelect.store(.second)
        let upper = UInt64(deviceFeatures.load().rawValue)
        let offered = VirtioFeatures(rawValue: upper << UInt32.bitWidth | lower)

        guard offered.contains(.version1) else {
            throw .notVersion1
        }

        if type == .network && !offered.contains(.networkMAC) { throw .missingMAC }

        let accepted = offered.intersection(type.acceptedFeatures)
        driverFeaturesSelect.store(.first)
        driverFeatures.store(FeatureWord(rawValue: UInt32(truncatingIfNeeded: accepted.rawValue)))
        driverFeaturesSelect.store(.second)
        driverFeatures.store(FeatureWord(rawValue: UInt32(truncatingIfNeeded: accepted.rawValue >> UInt32.bitWidth)))

        status.store([.acknowledge, .driver, .featuresOK])

        guard status.load().contains(.featuresOK) else {
            throw .featuresRefused
        }

        return accepted
    }

    /// Selects the queue, checks it is free and sizes it for this negotiation before publishing
    /// the cleared rings (virtio 1.3, 4.2.3.2).
    private func setUpQueue(
        _ index: Int, ringsAt base: UInt, queues: inout [SplitQueue]
    ) throws(VirtioSetupError) {
        queueSelect.store(Selector(rawValue: UInt32(index)))

        guard queueReady.load() == .notReady else {
            throw .queueInUse
        }

        let maximum = queueSizeMaximumRegister.load().rawValue
        guard let size = VirtqueueIndices.size(forDeviceMaximum: maximum) else { throw .queueUnavailable }

        if index == queues.count || queues[index].base != base || queues[index].size != size {
            guard let fresh = SplitQueue(ringsAt: base, deviceMaximum: maximum) else { throw .queueUnavailable }
            if index == queues.count {
                queues.append(fresh)
            } else {
                queues[index] = fresh
            }
        }

        queues[index].restart()
        let queue = queues[index]
        queueSize.store(QueueSize(rawValue: UInt32(queue.size)))
        storeAddress(queue.descriptorArea, at: Self.queueDescriptorAreaOffset)
        storeAddress(queue.driverArea, at: Self.queueDriverAreaOffset)
        storeAddress(queue.deviceArea, at: Self.queueDeviceAreaOffset)
        queueReady.store(.ready)
    }

    /// Writes the 64-bit physical `address` to the register pair at `offset`: its lower half, then
    /// its upper half.
    private func storeAddress(_ address: UInt64, at offset: UInt64) {
        let lower: WriteOnlyRegister<AddressHalf> = registers.writeOnlyRegister(at: offset)
        let upper: WriteOnlyRegister<AddressHalf> = registers.writeOnlyRegister(at: offset + Self.upperHalfOffset)

        lower.store(AddressHalf(rawValue: UInt32(truncatingIfNeeded: address)))
        upper.store(AddressHalf(rawValue: UInt32(truncatingIfNeeded: address >> UInt32.bitWidth)))
    }
}
