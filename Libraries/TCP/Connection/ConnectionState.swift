/// Where a connection is between its first segment and its last (RFC 9293, 3.3.2).
///
/// There is no LISTEN and no SYN-SENT: a connection begins with the peer's SYN.
public enum ConnectionState: Equatable, Sendable {
    /// The peer's SYN has come, and the answer is not acknowledged yet.
    case synchronizeReceived

    /// Both sides may send.
    case established

    /// This side has closed. The peer has not acknowledged that, and may still send.
    case finishWait1

    /// This side has closed and the peer knows. The peer may still send.
    case finishWait2

    /// The peer has closed. This side may still send.
    case closeWait

    /// Both have closed, and the peer has not acknowledged this side's FIN, which crossed its own.
    case closing

    /// Both have closed, the peer first, and it has not acknowledged this side's FIN.
    case lastAcknowledgment

    /// Both have closed and know it. The connection stays to answer a repeated FIN.
    case timeWait

    /// The connection is over.
    case closed
}
