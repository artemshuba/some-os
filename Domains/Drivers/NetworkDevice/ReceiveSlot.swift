import someOS

/// One long-lived task owns each slot. The chain is absent while that task awaits completion.
final class ReceiveSlot {
    struct Pending: ~Copyable {
        let part: ChainBuffer
        let request: VirtioRequest
    }

    var pending: Pending?

    init(_ pending: consuming Pending) {
        self.pending = consume pending
    }
}
