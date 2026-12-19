import SomeGraphics
import someOS

/// The trusted driver selects its source from boot-time capabilities.
public enum SeatSource: Int, BitwiseCopyable, Sendable {
    case keyboard
    case mouse
    case tablet
}

/// Completed reports only. A new life starts with reset, before its first report.
public enum SeatPacket: BitwiseCopyable, Transferable {
    case reset(SeatSource, UInt64)
    case key(UInt16, Int32, UInt8?, UInt8, UInt64)
    case pointer(SeatSource, PointerSample, UInt64)
}

/// Only the addressed client sees a copy. Coordinates and root translation refer to the displayed frame.
public enum SceneEvent: BitwiseCopyable, Transferable {
    case cancel(SeatSource, UInt64)
    case key(UInt16, Int32, UInt8, UInt64)
    case text(UInt8, UInt64)
    case pointer(SeatSource, PointerSample, Point, Point, UInt8, UInt64)
}

extension Sender where Message == SceneEvent {
    /// A stalled client cannot block the display. On overflow the compositor retires this stream.
    public func offer(_ event: SceneEvent) -> Bool { sendWithoutWaiting(event) }
}
