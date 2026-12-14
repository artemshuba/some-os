/// The GPU's 2D commands the display sends on its control queue: `virtio_gpu_ctrl_type` (virtio
/// 1.3, 5.7.6.7).
enum GPUCommand: UInt32 {
    /// `VIRTIO_GPU_CMD_GET_DISPLAY_INFO`: the scanouts, with their sizes.
    case getDisplayInfo = 0x0100

    /// `VIRTIO_GPU_CMD_RESOURCE_CREATE_2D`: a resource of a size and a format, on the host.
    case createResource = 0x0101

    /// `VIRTIO_GPU_CMD_SET_SCANOUT`: a scanout shows a rectangle of a resource.
    case setScanout = 0x0103

    /// `VIRTIO_GPU_CMD_RESOURCE_FLUSH`: a rectangle of a resource goes to the screens that show it.
    case flushResource = 0x0104

    /// `VIRTIO_GPU_CMD_TRANSFER_TO_HOST_2D`: a rectangle of a resource's backing goes into it.
    case transferToHost = 0x0105

    /// `VIRTIO_GPU_CMD_RESOURCE_ATTACH_BACKING`: guest pages back a resource, named by memory entries.
    case attachBacking = 0x0106

    /// `VIRTIO_GPU_RESP_OK_NODATA`: done, nothing to say.
    private static let doneWithNoData: UInt32 = 0x1100

    /// `VIRTIO_GPU_RESP_OK_DISPLAY_INFO`: done, with the scanouts.
    private static let doneWithDisplayInfo: UInt32 = 0x1101

    /// The response the device gives when it did the command: `VIRTIO_GPU_RESP_OK_DISPLAY_INFO` with
    /// the scanouts for `GET_DISPLAY_INFO`, else `VIRTIO_GPU_RESP_OK_NODATA` (virtio 1.3, 5.7.6.8).
    var doneType: UInt32 {
        switch self {
        case .getDisplayInfo: Self.doneWithDisplayInfo
        case .createResource, .setScanout, .flushResource, .transferToHost, .attachBacking: Self.doneWithNoData
        }
    }

    /// The command's name, for a line about it.
    var name: String {
        switch self {
        case .getDisplayInfo: "GET_DISPLAY_INFO"
        case .createResource: "RESOURCE_CREATE_2D"
        case .setScanout: "SET_SCANOUT"
        case .flushResource: "RESOURCE_FLUSH"
        case .transferToHost: "TRANSFER_TO_HOST_2D"
        case .attachBacking: "RESOURCE_ATTACH_BACKING"
        }
    }
}
