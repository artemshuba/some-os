import Arch
import Support

extension ConsoleInput {
    /// Serves a box's `read`: waits for bytes and puts them in `buffer` of its memory, `space`. Returns
    /// the call's result, how many bytes were read, at most ``TrapCall/readByteLimit``, or why none were.
    ///
    /// The whole buffer is checked before anything is taken, so a refused read loses no input. The
    /// mappings cannot change during the wait: only a call of the box's own adds one, and none goes.
    func read(
        to buffer: TrapCall.Buffer, in space: borrowing BoxAddressSpace, stoppingWhen shouldStop: () -> Bool,
        whileWaiting: (Bool) -> Void
    ) -> UInt64 {
        guard !buffer.isEmpty else {
            return 0
        }

        guard space.isMapped(buffer, for: .write) else {
            return TrapError.badAddress.registerValue
        }

        let room = Int(clamping: buffer.upperBound.rawValue - buffer.lowerBound.rawValue)

        switch read(upTo: min(room, TrapCall.readByteLimit), stoppingWhen: shouldStop, whileWaiting: whileWaiting) {
        case .bytes(let bytes)?:
            let isWritten = space.write(ByteArray(bytes), at: buffer.lowerBound)
            return isWritten ? UInt64(bytes.count) : TrapError.badAddress.registerValue

        case .lineDiscarded?:
            return TrapError.lineDiscarded.registerValue

        // A stopped box never sees the result of its last call.
        case .ended?, .empty?, nil:
            return 0
        }
    }
}
