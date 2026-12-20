import NetworkLink
import someOS

/// Something the service's main task has to see, with the frame when it is ``NetworkEventKind/frame``.
typealias NetworkEvent = Pair<NetworkEventKind, LinkFrame?>

/// What has happened.
enum NetworkEventKind: Transferable, BitwiseCopyable {
    /// A frame came.
    case frame

    /// The driver has dealt with the oldest frame it was given.
    case receipt(LinkReport)

    /// The owner of the service asks for its counts.
    case question

    /// The driver is gone.
    case closed
}
