import someOS

/// The client always replies on its own grant. A resize takes effect when the new surface arrives.
public struct WindowPaint: BitwiseCopyable, Transferable {
    public typealias Reply = Pair<WindowPaint, Surface>
    public typealias Client = Pair<Receiver<WindowPaint>, Sender<Reply>>
    public typealias Server = Pair<Sender<WindowPaint>, Receiver<Reply>>

    public let serial: Int
    public let width: Int
    public let height: Int
    public let byte: UInt8?
    public let stall: Bool

    public init(_ serial: Int, width: Int, height: Int, byte: UInt8?, stall: Bool = false) {
        self.serial = serial
        self.width = width
        self.height = height
        self.byte = byte
        self.stall = stall
    }

    /// Keep a full or dead peer out of the compositor's critical path.
    public func offer(to peer: borrowing Sender<Self>) -> Bool { peer.sendWithoutWaiting(self) }
}

/// The manager holds only the authority to retire its two clients and request display replacement.
public enum DesktopControl: BitwiseCopyable, Transferable {
    case retire(Int, stalled: Bool)
    case replaceDisplay
}
