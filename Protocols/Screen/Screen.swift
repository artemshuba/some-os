import someOS

/// The screen the display shows and the painter draws for: 640 by 480 pixels, each four bytes,
/// blue, green, red, then one the device ignores (`VIRTIO_GPU_FORMAT_B8G8R8X8_UNORM`), in rows left
/// to right, top to bottom.
///
/// These dimensions are fixed for the demo. EFI and the desktop use the detected ``ScreenMode``.
public enum Screen {
    /// The screen's width in pixels.
    public static let width = 640

    /// The screen's height in pixels.
    public static let height = 480

    /// The bytes of a pixel.
    public static let pixelByteCount = 4

    /// The bytes of a whole frame.
    public static var frameByteCount: Int {
        width * height * pixelByteCount
    }

    /// The pages of a whole frame: 300.
    public static var framePages: Int {
        (frameByteCount + PageBuffer.pageByteCount - 1) / PageBuffer.pageByteCount
    }
}
