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

    /// Whether the peer may still send data.
    var takesData: Bool { self == .established || self == .finishWait1 || self == .finishWait2 }

    /// Whether an explicit abort still has to tell the peer (RFC 9293, 3.10.5).
    var resetsOnAbort: Bool {
        switch self {
        case .synchronizeReceived, .established, .finishWait1, .finishWait2, .closeWait: true
        case .closing, .lastAcknowledgment, .timeWait, .closed: false
        }
    }

    /// The state once this side has closed. A connection whose peer has not answered stays as it is.
    var afterClose: ConnectionState {
        switch self {
        case .established: .finishWait1
        case .closeWait: .lastAcknowledgment
        default: self
        }
    }

    /// The state once the peer has acknowledged all this side sent, its FIN included.
    var afterFinishAcknowledged: ConnectionState {
        switch self {
        case .finishWait1: .finishWait2
        case .closing: .timeWait
        case .lastAcknowledgment: .closed
        default: self
        }
    }

    /// The state once all the peer sent has come, its FIN included.
    var afterPeersFinish: ConnectionState {
        switch self {
        case .established: .closeWait
        case .finishWait1: .closing
        case .finishWait2: .timeWait
        default: self
        }
    }

    /// When a closing state expires without another segment, independently of retransmissions.
    func deadline(from now: TransportInstant, limits: ConnectionLimits) -> TransportInstant? {
        switch self {
        case .finishWait2: now.advanced(byNanoseconds: limits.finishWaitNanoseconds)
        case .timeWait: now.advanced(byNanoseconds: limits.timeWaitNanoseconds)
        default: nil
        }
    }
}
