import Support
import someOS

/// What a slot reaches: the kernel's side of one capability.
enum SlotContent {
    /// A console channel (someOS's `Console`, a box's console handle).
    case console(ConsoleChannel)

    /// A console's input, for reading (a box's input handle).
    case input(ConsoleInput)

    /// The writing end of a pipe between two boxes (a box's output handle).
    case pipeWriter(BytePipe)

    /// The reading end of a pipe between two boxes (a box's input handle).
    case pipeReader(BytePipe)

    /// One sender of a channel (someOS's `Sender`).
    case sender(Channel)

    /// A channel's receiver (someOS's `Receiver`).
    case receiver(Channel)

    /// A device's register window (someOS's `DeviceRegisters`).
    case registers(DeviceWindow)

    /// A device's interrupt line (someOS's `DeviceInterrupt`).
    case interrupt(DeviceLine)

    /// A quota of pages (someOS's `PageAllowance`).
    case allowance(PageAccount)

    /// A run of page frames (someOS's `PageBuffer`).
    case buffer(BufferFrames)

    /// A virtio device (someOS's `VirtioDevice`).
    case virtio(VirtioPort)

    /// A clock (someOS's `MonotonicClock`).
    case clock(DomainClock)

    /// The channel the slot reaches, for either end.
    var channel: Channel? {
        switch self {
        case .sender(let channel), .receiver(let channel): channel
        case .console, .input, .pipeWriter, .pipeReader, .registers, .interrupt, .allowance, .buffer, .virtio, .clock:
            nil
        }
    }

    /// Whether closing the slot resets a device: a virtio device's.
    var resetsDevice: Bool {
        if case .virtio = self {
            return true
        }

        return false
    }

    /// What opening a slot does to what it reaches: a console channel counts one more writer, a
    /// console's input one more reader, and a pipe one more at that end. A
    /// channel counts its first sender and its receiver when it is made, and a duplicate sender when
    /// it is duplicated.
    func endpointOpened() {
        switch self {
        case .console(let channel): channel.openWriter()
        case .input(let input): input.openReader()
        case .pipeWriter(let pipe): pipe.openWriter()
        case .pipeReader(let pipe): pipe.openReader()
        case .sender, .receiver, .registers, .interrupt, .allowance, .buffer, .virtio, .clock: break
        }
    }

    /// What closing the slot does to what it reaches: a console channel loses a writer, and closes
    /// with its last, so its reader stops; a console's input loses a reader, and what it left unread
    /// with the last; a pipe loses one at that end, and the other end is told once none is left; a
    /// channel loses a sender or its receiver; a device line is
    /// disabled, and its waiters find it closed; a buffer's frames go back, or to the port of the
    /// device it is attached to, which gives them back once the device is reset; a virtio device is
    /// reset, and the buffers it held go back. Returns the envelopes that will now never be received, whose
    /// slots the caller closes.
    func endpointClosed() -> [Envelope] {
        switch self {
        case .console(let channel):
            channel.closeWriter()
            return []

        case .input(let input):
            input.closeReader()
            return []

        case .pipeWriter(let pipe):
            pipe.closeWriter()
            return []

        case .pipeReader(let pipe):
            pipe.closeReader()
            return []

        case .sender(let channel):
            channel.removeSender()
            return []

        case .receiver(let channel):
            return channel.closeReceiver()

        // No task waits on a clock through a slot that closes: each has the capability while it waits.
        case .registers, .allowance, .clock:
            return []

        case .interrupt(let line):
            line.close()
            return []

        case .buffer(let frames):
            if let port = frames.attachment {
                port.letGo(frames)
            } else {
                frames.release()
            }

            return []

        case .virtio(let port):
            port.close()
            return []
        }
    }

    /// What the end of `holder`, which holds the slot, does to what it reaches, before the slot
    /// closes or, for a slot lent to its next life, stays open: a channel, a clock or a device line
    /// forgets the holder's waiting tasks, and the line is disabled until the next life arms it.
    func holderEnded(_ holder: SlotHolder) {
        switch self {
        case .sender(let channel), .receiver(let channel):
            channel.dropWaiters(heldBy: holder)

        case .interrupt(let line):
            line.reset(droppingWaitersOf: holder)

        case .virtio(let port):
            port.holderEnded(holder)

        case .clock(let clock):
            clock.dropWaits(heldBy: holder)

        case .console, .input, .pipeWriter, .pipeReader, .registers, .allowance, .buffer:
            break
        }
    }

    /// Registers a task of `holder` waiting on `side` of what the slot reaches; wakes it at once
    /// when the slot reaches nothing it can wait on that way, for it to try again and find out.
    func wait(_ waker: TaskWaker, id: UInt64, heldBy holder: SlotHolder, _ side: WaitSide) {
        switch (self, side) {
        case (.sender(let channel), .send), (.receiver(let channel), .receive):
            channel.wait(waker, id: id, heldBy: holder, side)

        case (.interrupt(let line), .interrupt):
            line.wait(waker, id: id, heldBy: holder)

        case (.virtio(let port), .completion(let number)):
            port.wait(for: number, waker, id: id, heldBy: holder)

        case (.clock(let clock), .deadline(let moment)):
            clock.sleep(waker, id: id, heldBy: holder, until: moment)

        default:
            waker.wake()
        }
    }

    /// Wakes the waiting task `id` of what the slot reaches, if it still waits.
    func cancelWait(id: UInt64) {
        switch self {
        case .sender(let channel), .receiver(let channel):
            channel.cancelWait(id: id)

        case .interrupt(let line):
            line.cancelWait(id: id)

        case .virtio(let port):
            port.line.cancelWait(id: id)

        case .clock(let clock):
            clock.cancelWait(id: id)

        case .console, .input, .pipeWriter, .pipeReader, .registers, .allowance, .buffer:
            break
        }
    }
}
