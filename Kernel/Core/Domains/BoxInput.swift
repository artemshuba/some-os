import Arch
import Support

/// What a box's `read` takes bytes from.
enum BoxInput {
    /// A console's input, a line at a time.
    case console(ConsoleInput)

    /// What another box writes.
    case pipe(BytePipe)

    /// Serves a box's `read`: waits for bytes and puts them in `buffer` of its memory, `space`. Returns
    /// the call's result, how many bytes were read, or why none were. A console gives at most
    /// ``TrapCall/readByteLimit`` at once, a pipe at most all it holds.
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
        let taken: [UInt8]

        switch self {
        case .console(let input):
            let limit = min(room, TrapCall.readByteLimit)

            switch input.read(upTo: limit, stoppingWhen: shouldStop, whileWaiting: whileWaiting) {
            case .bytes(let bytes)?: taken = bytes
            case .lineDiscarded?: return TrapError.lineDiscarded.registerValue

            // A stopped box never sees the result of its last call.
            case .ended?, .empty?, nil: return 0
            }

        case .pipe(let pipe):
            // Nothing at the end of the input, or for a stopped box.
            guard let bytes = pipe.read(upTo: room, stoppingWhen: shouldStop), !bytes.isEmpty else {
                return 0
            }

            taken = bytes
        }

        let isWritten = space.write(ByteArray(taken), at: buffer.lowerBound)
        return isWritten ? UInt64(taken.count) : TrapError.badAddress.registerValue
    }

    /// Lets a box that waits here check whether to stop.
    func interruptReader() {
        switch self {
        case .console(let input): input.interruptReader()
        case .pipe(let pipe): pipe.interruptReader()
        }
    }
}
