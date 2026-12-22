import NetworkLink
import Transport
import someOS

/// Something the service's main task has to see, with what came with it.
typealias NetworkEvent = Pair<NetworkEventKind, NetworkCargo>

/// The capabilities that come with an event: a page, a server's offer of a stream, or a grant for a port.
typealias NetworkCargo = Pair<PageBuffer?, Pair<StreamOffer?, ListenerGrant?>>

/// What has happened.
enum NetworkEventKind: Transferable, BitwiseCopyable {
    /// A frame came, in this range of the page.
    case frame(FrameRange)

    /// The driver has dealt with the oldest frame it was given.
    case receipt(LinkReport)

    /// The owner of the service asks for its counts.
    case question

    /// The driver is gone.
    case closed

    /// A server may listen on a port, as the grant says.
    case listener

    /// The listener of this number offers a stream.
    case offer(UInt32)

    /// The server let the listener of this number go.
    case listenerClosed(UInt32)

    /// A server asks this of its stream, with the page of a read or a write.
    case request(StreamTag, StreamRequestKind)

    /// The server let its stream go.
    case streamClosed(StreamTag)

    /// The event of this kind, with what comes with it.
    func event(
        page: consuming PageBuffer? = nil, offer: consuming StreamOffer? = nil,
        listener: consuming ListenerGrant? = nil
    ) -> NetworkEvent {
        Pair(self, Pair(page, Pair(offer, listener)))
    }
}
