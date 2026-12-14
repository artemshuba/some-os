/// What the GPU answered a command: the response's type and the first words of its data.
struct GPUReply {
    /// The response's type (virtio 1.3, 5.7.6.7): the command's ``GPUCommand/doneType`` when the
    /// device did it, or an error, from `0x1200`.
    let type: UInt32

    /// The 32-bit words after the response's header, as many as the command asked for.
    let words: [UInt32]
}
