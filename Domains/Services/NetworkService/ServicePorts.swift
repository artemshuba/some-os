import NetworkLink
import someOS

/// The channels the service listens to: the driver's frames and its receipts, and its owner's questions,
/// each answered with one ``NetworkProgress``.
///
/// They come in one message, so that each can move to the task that listens to it: a grant is only lent.
public typealias ServicePorts = Pair<Pair<Receiver<LinkFrame>, Receiver<LinkReport>>, Receiver<Bool>>
