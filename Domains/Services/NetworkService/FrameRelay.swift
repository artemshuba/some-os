import NetworkLink
import someOS

/// Passes the driver's frames on to the main task, which waits on one channel for everything.
final class FrameRelay: Sendable {
    private let frames: Receiver<LinkFrame>
    private let events: Sender<NetworkEvent>

    init(_ frames: consuming Receiver<LinkFrame>, _ events: borrowing Sender<NetworkEvent>) throws(ChannelError) {
        self.frames = frames
        self.events = try events.duplicate()
    }

    /// Runs until the driver or the main task is gone.
    func listen() async {
        while let frame = try? await frames.receive() {
            let range = frame.first

            guard (try? await events.send(NetworkEventKind.frame(range).event(page: frame.second))) != nil else {
                return
            }
        }

        try? await events.send(NetworkEventKind.closed.event())
    }
}
