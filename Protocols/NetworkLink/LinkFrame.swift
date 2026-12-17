import someOS

/// Moving a frame transfers its message page, never the DMA mapping.
public typealias LinkFrame = Pair<FrameRange, PageBuffer>

/// A range in the message page. Each consumer checks it against its actual page.
public struct FrameRange: Transferable, BitwiseCopyable {
    public let offset: Int
    public let length: Int

    public init(offset: Int = 0, length: Int) {
        self.offset = offset
        self.length = length
    }
}
