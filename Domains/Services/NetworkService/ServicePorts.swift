import NetworkLink
import Transport
import someOS

/// The channels the service listens to: the driver's frames and its receipts, its owner's questions,
/// each answered with one ``NetworkProgress``, and its owner's grants for the ports that servers listen on.
///
/// They come in one message, so that each can move to the task that listens to it: a grant is only lent.
public typealias ServicePorts = Pair<
    Pair<Receiver<LinkFrame>, Receiver<LinkReport>>, Pair<Receiver<Bool>, Receiver<ListenerGrant>>
>
