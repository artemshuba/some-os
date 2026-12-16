import Support

/// The Arm PL011 serial port, with polled input and output.
///
/// A write waits until the transmit queue has room, so this is for diagnostics, not bulk output.
/// The driver holds the register offsets and bits of the port (Arm DDI 0183G, the PrimeCell UART
/// (PL011) Technical Reference Manual, r1p5) and no address: it is handed its registers as an
/// ``MMIORegion`` and owns them from then on.
///
/// Each register it uses has its own value type, so storing the bits of one register into another
/// does not compile.
///
/// - Context: Any. Takes no lock; the caller serializes writers.
public struct PL011: ~Copyable {
    // MARK: - Register values

    /// One character from the receive queue or for the transmit queue, `UARTDR`
    /// (Arm DDI 0183G, Table 3-2, bits 7:0 `DATA`).
    private struct Data: RegisterValue {
        let rawValue: UInt32

        init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        /// The character `byte`, with the register's upper bits clear.
        init(byte: UInt8) {
            self.rawValue = UInt32(byte)
        }
    }

    /// The flag register, `UARTFR`: the state of the queues (Arm DDI 0183G, Table 3-4).
    private struct Flags: OptionSet, RegisterValue {
        /// UARTFR.RXFE, bit 4 (Arm DDI 0183G, Table 3-4).
        static let receiveQueueEmpty = Flags(rawValue: 1 << 4)

        /// `UARTFR.TXFF`, bit 5: the transmit queue is full, or with the queues disabled, the
        /// transmit holding register is (Arm DDI 0183G, Table 3-4).
        static let transmitQueueFull = Flags(rawValue: 1 << 5)

        let rawValue: UInt32
    }

    /// The line control register, `UARTLCR_H`: the frame format and the queues (Arm DDI 0183G,
    /// Table 3-10).
    private struct LineControl: OptionSet, RegisterValue {
        /// `UARTLCR_H.FEN`, bit 4: the transmit and receive queues are enabled (Arm DDI 0183G,
        /// Table 3-10).
        static let queuesEnabled = LineControl(rawValue: 1 << 4)

        /// `UARTLCR_H.WLEN`, bits 6:5 set to `0b11`: eight data bits per frame (Arm DDI 0183G,
        /// Table 3-10).
        static let eightBitWords = LineControl(rawValue: 0b11 << 5)

        let rawValue: UInt32
    }

    /// The control register, `UARTCR`: which parts of the port run (Arm DDI 0183G, Table 3-12).
    private struct Control: OptionSet, RegisterValue {
        /// `UARTCR.UARTEN`, bit 0: the port is enabled (Arm DDI 0183G, Table 3-12).
        static let portEnabled = Control(rawValue: 1 << 0)

        /// UARTCR.RXE, bit 9 (Arm DDI 0183G, Table 3-12).
        static let receiveEnabled = Control(rawValue: 1 << 9)

        /// `UARTCR.TXE`, bit 8: the transmit section is enabled (Arm DDI 0183G, Table 3-12).
        static let transmitEnabled = Control(rawValue: 1 << 8)

        let rawValue: UInt32
    }

    // MARK: - Register layout

    /// The offset of the data register, `UARTDR`, in bytes (Arm DDI 0183G, Table 3-1).
    private static let dataOffset: UInt64 = 0x000

    /// The offset of the flag register, `UARTFR`, in bytes (Arm DDI 0183G, Table 3-1).
    private static let flagsOffset: UInt64 = 0x018

    /// The offset of the line control register, `UARTLCR_H`, in bytes (Arm DDI 0183G, Table 3-1).
    private static let lineControlOffset: UInt64 = 0x02C

    /// The offset of the control register, `UARTCR`, in bytes (Arm DDI 0183G, Table 3-1).
    private static let controlOffset: UInt64 = 0x030

    /// The size of the port's register block in bytes: offsets `0x000` to `0xFFC`, the last being
    /// `UARTPCellID3` (Arm DDI 0183G, Table 3-1). QEMU's model claims the same 4 KiB (QEMU 11.1.4
    /// hw/char/pl011.c, `pl011_init`).
    private static let registerBlockByteCount: UInt64 = 0x1000

    // MARK: - Text

    /// The line feed that ends a line of the kernel's text.
    private static let lineFeed = UInt8(ascii: "\n")

    /// The carriage return a terminal needs before a line feed to start the next line at its left
    /// edge.
    private static let carriageReturn = UInt8(ascii: "\r")

    // MARK: - State

    /// The port's registers, owned for the life of the driver.
    private let registers: MMIORegion

    #if EFI_KERNEL
        /// A bounded pre-heap transcript carried across discovery and replayed once.
        var transcript = InlineArray<1024, UInt8>(repeating: 0)
        var recorded = 0

        /// Stops recording even if no monitor was discovered.
        public mutating func replayBoot(to body: (UInt8) -> Void) {
            for index in 0..<recorded {
                body(transcript[index])
            }
            recorded = transcript.count
        }
    #endif

    private var data: Register<Data> {
        registers.register(at: Self.dataOffset)
    }

    private var flags: Register<Flags> {
        registers.register(at: Self.flagsOffset)
    }

    private var lineControl: Register<LineControl> {
        registers.register(at: Self.lineControlOffset)
    }

    private var control: Register<Control> {
        registers.register(at: Self.controlOffset)
    }

    // MARK: - Bring-up

    /// Takes ownership of the port's registers and enables the transmitter.
    ///
    /// Sets the frame to eight data bits with the queues enabled, then enables the port and its
    /// transmitter. The persistent system also enables the receiver. The
    /// baud rate is left as it is: QEMU ignores it, and on a real board it depends on the port's
    /// clock, which the device tree describes.
    ///
    /// - Throws: ``MMIOError/regionTooSmall(requiredByteCount:actualByteCount:)`` when `registers`
    ///   is shorter than the port's register block. The port is not touched then.
    /// - Context: Early boot or thread, and inside `panic`, which takes the port over from its first
    ///   owner.
    public init(registers: consuming MMIORegion) throws(MMIOError) {
        guard registers.byteCount >= Self.registerBlockByteCount else {
            throw .regionTooSmall(
                requiredByteCount: Self.registerBlockByteCount,
                actualByteCount: registers.byteCount
            )
        }

        self.registers = registers

        // Two stores, not the manual's reprogramming sequence (disable, wait for the character in
        // flight, flush, reprogram, enable; Arm DDI 0183G, sections 3.3.7 and 3.3.8), which is
        // left out on purpose until the driver meets a real UART: QEMU's PL011 ignores the baud
        // rate and transmits while disabled, so no test in QEMU could tell a right sequence from a
        // wrong one. The manual forbids changing the line control register while the port is
        // enabled. The first bring-up finds the port disabled. On the panic path the port is
        // already enabled, and this store writes the line control register with the value it
        // already holds; the port is never disabled, so no transmission is cut short.
        lineControl.store(LineControl.eightBitWords.union(.queuesEnabled))

        // QEMU resets the control register with transmit and receive enabled but the port itself
        // disabled; it prints what is written then, but logs a guest error (QEMU 11.1.4
        // hw/char/pl011.c, `pl011_reset` and `pl011_write_txdata`). `union`, not an array
        // literal: the literal builds an array, and the kernel has no heap.
        let output = Control.portEnabled.union(.transmitEnabled)
        #if EFI_KERNEL
            control.store(output.union(.receiveEnabled))
        #else
            control.store(output)
        #endif
    }

    // MARK: - Receiving

    /// Reads one queued character without waiting. Drop bytes with UARTDR error bits set
    /// (Arm DDI 0183G, Table 3-2). Only the console owner consumes input.
    public func receive() -> UInt8? {
        guard !flags.load().contains(.receiveQueueEmpty) else { return nil }

        return UInt8(exactly: data.load().rawValue)
    }

    // MARK: - Sending

    /// Sends one byte as it is, waiting while the transmit queue is full.
    ///
    /// - Important: The wait has no bound. A port whose transmit queue never drains hangs the
    ///   caller here.
    /// - Context: Any. Takes no lock; the caller serializes writers.
    public func transmit(_ byte: UInt8) {
        while flags.load().contains(.transmitQueueFull) {
            continue
        }

        data.store(Data(byte: byte))
    }
}

extension PL011: ByteSink {
    /// Sends one byte of text, with a carriage return before every line feed.
    public mutating func write(_ byte: UInt8) {
        #if EFI_KERNEL
            if recorded < transcript.count {
                transcript[recorded] = byte
                recorded += 1
            }
        #endif

        if byte == Self.lineFeed {
            transmit(Self.carriageReturn)
        }

        transmit(byte)
    }
}
