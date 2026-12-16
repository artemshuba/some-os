#if EFI_KERNEL
    import Drivers
    import Support
    import Terminal
    import someOS

    /// One serial stream with an optional graphical reader. Never wait for a frame under the kernel lock.
    struct BootSession: ~Copyable, ByteSink {
        private var serial: Drivers.Console
        private var output: Sender<TerminalPacket>?
        private var packet = TerminalPacket(.diagnostic)
        private var dirty = false
        private var idleTicks: UInt64 = 0

        private var queued = 0

        /// Limit the number of prompt changes during a large paste.
        var needsFlush: Bool { queued >= 16 }

        /// Replay early kernel bytes to the new reader without echoing them to serial a second time.
        init(_ port: consuming Drivers.Console, gpu: consuming VirtioDomainDevice?) {
            var port = port
            let output = GraphicalOutput.start(gpu, serial: &port)
            var history: [UInt8] = []
            port.replayBoot { history.append($0) }
            serial = port
            self.output = consume output
            for byte in history { append(byte) }
        }

        /// Serial input remains available even when the display is offline.
        func receive() -> UInt8? { serial.receive() }

        /// Serial writes are immediate. The terminal draws once per input batch.
        mutating func write(_ byte: UInt8) {
            serial.write(byte)
            append(byte)
        }

        /// Mark the next run of bytes with its semantic role.
        mutating func begin(_ kind: TerminalPacket.Kind) {
            if packet.count > 0 { send(present: false) }
            packet = TerminalPacket(kind)
        }

        /// One call at the prompt and after each boot loop tick.
        mutating func flush() {
            guard output != nil else { return }
            if dirty {
                send(present: true)
                queued = 0
                idleTicks = 0
                dirty = false
            } else {
                idleTicks += 1
                if idleTicks == BootTicks.ticksPerSecond / 2 {
                    var pulse = TerminalPacket(.blink)
                    pulse.present = true
                    _ = output?.sendWithoutWaiting(pulse)
                    idleTicks = 0
                }
            }
        }

        private mutating func append(_ byte: UInt8) {
            guard output != nil else { return }
            if packet.count == packet.bytes.count { send(present: false) }
            packet.bytes[packet.count] = byte
            packet.count += 1
            dirty = true
        }

        private mutating func send(present: Bool) {
            queued += 1
            packet.present = present
            if output?.sendWithoutWaiting(packet) == false {
                output = nil
                serial.writeDiagnostic("terminal unavailable, serial only\n")
            }
            packet = TerminalPacket(packet.kind)
        }
    }
#endif
