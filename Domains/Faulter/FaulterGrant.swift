import SwiftOS

/// What a faulter is started with: how to fail, the number to fail with, and a sender it holds and
/// never sends on, so that its peer learns of its end.
public struct FaulterGrant: ~Copyable, Sendable {
    /// How the faulter fails.
    public let fault: FaultKind

    /// The number it fails with: the kernel's, so the compiler cannot see the failure coming.
    public let number: Int

    /// A sender whose channel closes when the faulter ends, if it was given one.
    public let peer: Sender<Int>?

    public init(fault: FaultKind, number: Int, peer: consuming Sender<Int>?) {
        self.fault = fault
        self.number = number
        self.peer = peer
    }
}
