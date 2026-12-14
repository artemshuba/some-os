import SwiftOS

/// The size of the screen the display draws on, as the GPU reports its first scanout.
struct DisplayMode {
    /// Its width in pixels.
    let width: Int

    /// Its height in pixels.
    let height: Int

    /// The bytes of a frame of this size.
    var frameByteCount: Int {
        width * height * TestPattern.pixelByteCount
    }

    /// The pages of a frame of this size.
    var framePages: Int {
        (frameByteCount + PageBuffer.pageByteCount - 1) / PageBuffer.pageByteCount
    }

    /// The whole screen, as a command's `virtio_gpu_rect`: x, y, width and height.
    var wholeScreen: [UInt32] {
        [0, 0, UInt32(width), UInt32(height)]
    }
}
