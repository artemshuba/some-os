/// What a slot reaches: the kernel's side of one capability.
enum SlotContent {
    /// A console channel (SwiftOS's `Console`, a box's console handle).
    case console(ConsoleChannel)

    /// One sender of a channel (SwiftOS's `Sender`).
    case sender(Channel)

    /// A channel's receiver (SwiftOS's `Receiver`).
    case receiver(Channel)

    /// The channel the slot reaches, for either end.
    var channel: Channel? {
        switch self {
        case .console: nil
        case .sender(let channel), .receiver(let channel): channel
        }
    }

    /// What opening a slot does to what it reaches: a console channel counts one more writer. A
    /// channel counts its first sender and its receiver when it is made, and a duplicate sender when
    /// it is duplicated.
    func endpointOpened() {
        if case .console(let channel) = self {
            channel.openWriter()
        }
    }

    /// What closing the slot does to what it reaches: a console channel loses a writer, and closes
    /// with its last, so its reader stops; a channel loses a sender or its receiver. Returns the
    /// envelopes that will now never be received, whose slots the caller closes.
    func endpointClosed() -> [Envelope] {
        switch self {
        case .console(let channel):
            channel.closeWriter()
            return []

        case .sender(let channel):
            channel.removeSender()
            return []

        case .receiver(let channel):
            return channel.closeReceiver()
        }
    }
}
