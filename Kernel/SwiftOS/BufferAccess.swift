/// What a device does with a buffer it is given: reads it, or writes it.
public enum BufferAccess: Sendable {
    /// The device reads the buffer: a request, data to store or send.
    case deviceReads

    /// The device writes the buffer: data it fills, an answer.
    case deviceWrites
}
