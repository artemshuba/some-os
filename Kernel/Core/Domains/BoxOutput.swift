import Arch
import Support

/// What a box's `write` puts bytes in.
enum BoxOutput {
    /// A console channel.
    case console(ConsoleChannel)

    /// What another box reads.
    case pipe(BytePipe)

    /// Serves a box's `write` of `buffer` of its memory, `space`, waiting for room. Returns the call's result,
    /// how many bytes were written, or why none were. A buffer the box does not have whole writes nothing.
    func write(
        from buffer: TrapCall.Buffer, in space: borrowing BoxAddressSpace, stoppingWhen shouldStop: () -> Bool
    ) -> UInt64 {
        switch self {
        case .console(let channel):
            let writtenCount = space.withBytes(of: buffer, for: .read) { bytes in
                channel.write(bytes, stoppingWhen: shouldStop)
            }

            return writtenCount.map { UInt64($0) } ?? TrapError.badAddress.registerValue

        case .pipe(let pipe):
            return Self.write(buffer, of: space, to: pipe, stoppingWhen: shouldStop)
        }
    }

    /// Lets a box that waits here check whether to stop.
    func interruptWriter() {
        switch self {
        case .console(let channel): channel.interruptWriter()
        case .pipe(let pipe): pipe.interruptWriter()
        }
    }

    /// Writes `buffer` of the box's memory, `space`, to `pipe`.
    ///
    /// The buffer comes in stretches of frames. Once the pipe takes less than a whole stretch, its reader is
    /// gone or the box is stopped, and the stretches after it are left alone.
    private static func write(
        _ buffer: TrapCall.Buffer, of space: borrowing BoxAddressSpace, to pipe: BytePipe,
        stoppingWhen shouldStop: () -> Bool
    ) -> UInt64 {
        guard !buffer.isEmpty else {
            return 0
        }

        var writtenCount = 0
        var isCutShort = false

        let mappedCount = space.withBytes(of: buffer, for: .read) { bytes in
            guard !isCutShort else {
                return
            }

            let count = pipe.write(bytes, stoppingWhen: shouldStop)
            writtenCount += count
            isCutShort = count < bytes.count
        }

        guard mappedCount != nil else {
            return TrapError.badAddress.registerValue
        }

        // A stopped box may get here with nothing written too, and never sees the result of its last call.
        return writtenCount > 0 ? UInt64(writtenCount) : TrapError.readerGone.registerValue
    }
}
