import Drivers
import Screen
import Support
import Terminal
import someOS

/// One serial stream with an optional graphical reader. Never wait for a frame under the kernel lock.
struct BootSession: ~Copyable, ByteSink {
    private let info: BootInfo
    private var serial: Drivers.Console
    private var keyboard: KeyboardInput?
    private var output: GraphicalOutput?
    private var packet = TerminalPacket(.output)
    private var dirty = false

    /// The tick of the last change on the display, from which the caret's blinking is counted.
    private var lastChange: UInt64 = 0

    private var queued = 0

    /// Limit the number of prompt changes during a large paste.
    var needsFlush: Bool { queued >= 16 }

    /// Whether the terminal has so many frames to present that more output could overflow its channel.
    /// Never true without a display.
    var isBehind: Bool {
        mutating get { output?.isBehind == true }
    }

    /// Capture the negotiated mode and the boot facts once for both forms of the summary.
    init(
        _ port: consuming Drivers.Console, cores: Int, memoryMiB: UInt64,
        input: BootInfo.Keyboard, keyboard: consuming KeyboardInput?, display: consuming GraphicalOutput?,
        dataDisk: BootInfo.DataDisk = .absent
    ) {
        let mode = display?.mode
        output = consume display
        self.keyboard = consume keyboard
        serial = port
        info = BootInfo(cores: cores, memoryMiB: memoryMiB, mode: mode, keyboard: input, dataDisk: dataDisk)
    }

    /// Preserve earlier echo before the panel. Keep serial output plain ASCII.
    mutating func summary() {
        begin(.summary(info))
        if output != nil {
            send(present: false)
            dirty = true
        }
        begin(.output)
        for byte in info.title.utf8 { serial.write(byte) }
        serial.write("\n")
        for (label, value) in info.fields {
            for byte in label.utf8 { serial.write(byte) }
            serial.write(": ")
            for byte in value.utf8 { serial.write(byte) }
            serial.write("\n")
        }
    }

    /// Serial input remains available even when the display is offline.
    mutating func receive(preferKeyboard: Bool) -> (byte: UInt8, source: InputSource)? {
        if keyboard?.hasEnded == true {
            keyboard?.join()
            keyboard = nil
            serial.writeDiagnostic("keyboard unavailable\n")
        }
        if preferKeyboard, let byte = keyboard?.receive() { return (byte, .keyboard) }
        if let byte = serial.receive() { return (byte, .serial) }
        if !preferKeyboard, let byte = keyboard?.receive() { return (byte, .keyboard) }
        return nil
    }

    /// Service failures stay on the serial diagnostic path.
    mutating func diagnose(_ message: StaticString) {
        serial.writeDiagnostic(message)
    }

    /// Serial writes are immediate. The terminal draws once per input batch.
    mutating func write(_ byte: UInt8) {
        serial.write(byte)
        append(byte)
    }

    /// Writes each of `bytes`.
    mutating func write(_ bytes: [UInt8]) {
        for byte in bytes {
            write(byte)
        }
    }

    /// Mark the next run of bytes with its semantic role.
    mutating func begin(_ kind: TerminalPacket.Kind) {
        if packet.count > 0 { send(present: false) }
        packet = TerminalPacket(kind)
    }

    /// Poll presentation on every turn. Hold a partial command until its prompt or batch boundary.
    mutating func flush(atBoundary: Bool = true) {
        guard output != nil else { return }
        if output?.poll() == false {
            disconnect()
        } else if !atBoundary {
            return
        } else if dirty {
            send(present: true)
            queued = 0
            lastChange = InterruptPath.tickCount
            dirty = false
        } else if InterruptPath.tickCount &- lastChange >= BootTicks.ticksPerSecond / 2 {
            var pulse = TerminalPacket(.blink)
            pulse.present = true
            if output?.send(pulse) == false { disconnect() }
            lastChange = InterruptPath.tickCount
        }
    }

    /// Commit to shutdown before yielding to the interpreter or the final frame.
    func stopInput() {
        output?.suppressRestarts()
        keyboard?.stop()
    }

    /// Wait for outstanding surfaces at a quiescent boundary, subject to the presentation deadline.
    mutating func drain() {
        if dirty { flush() }
        if output?.drain() == false { disconnect() }
    }

    /// The interpreter has joined. Serial outlives both optional branches.
    consuming func finish() -> Drivers.Console {
        drain()
        output?.stop()
        output = nil
        keyboard?.join()
        keyboard = nil
        return serial
    }

    private mutating func disconnect() {
        output?.stop()
        output = nil
        queued = 0
        dirty = false
        serial.writeDiagnostic("terminal unavailable, serial only\n")
    }

    private mutating func append(_ byte: UInt8) {
        guard output != nil else { return }
        if packet.count == packet.bytes.count { send(present: false) }
        packet.bytes[packet.count] = byte
        packet.count += 1
        dirty = true
    }

    private mutating func send(present: Bool) {
        guard output != nil else { return }
        queued += 1
        packet.present = present
        if output?.send(packet) == false { disconnect() }
        packet = TerminalPacket(packet.kind)
    }
}
