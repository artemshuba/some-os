/// The commands of a virtio block request's header, `type` (virtio 1.3, 5.2.6).
enum VirtioBlockCommand: UInt32 {
    /// `VIRTIO_BLK_T_IN`: the device reads sectors into the data.
    case read = 0

    /// `VIRTIO_BLK_T_OUT`: the device writes the data to sectors.
    case write = 1

    /// `VIRTIO_BLK_T_FLUSH`: the device makes its answered writes durable.
    case flush = 4
}
