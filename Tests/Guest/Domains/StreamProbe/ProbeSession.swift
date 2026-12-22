import Transport
import someOS

/// One accepted stream of the probe, which does what its first four bytes ask.
///
/// An actor, so that the stream can move into the task that serves it: the task takes it out once, and
/// uses it alone.
actor ProbeSession {
    /// How long a read of `LATE` waits for bytes that the peer holds back.
    private static let lateWaitNanoseconds: UInt64 = 300_000_000

    /// How long `LATE` sleeps after its read ran out, so that what comes meanwhile waits for the next read.
    private static let lateSleepNanoseconds: UInt64 = 500_000_000

    /// How long each write of `SLOW` may wait for the connection to take its bytes.
    private static let slowWaitNanoseconds: UInt64 = 300_000_000

    /// How many pages `SLOW` writes: more than the connection's buffer holds.
    private static let slowPageCount = 4

    /// How long KEEP retains the handle after both ends, across the next connections.
    private static let keepNanoseconds: UInt64 = 5_000_000_000

    /// The pattern's length: a prime, so that no page repeats another.
    private static let patternLength = 251

    /// How many bytes `DROP` writes before it faults.
    private static let dropByteCount = 7

    private var stream: ByteStream?
    private let tools: ProbeTools

    init(_ stream: consuming ByteStream, tools: ProbeTools) {
        self.stream = .some(stream)
        self.tools = tools
    }

    /// Does what the stream asks. Any other failure ends it as it is: one that was not finished is reset.
    func run() async {
        guard var stream = stream.take() else {
            return
        }

        do throws(StreamError) {
            guard let first = try await stream.read(using: tools.allowance) else {
                return
            }

            switch first.withBytes({ ProbeCommand($0) }) {
            case .echo?:
                try await stream.write(first)
                try await echo(&stream)

            case .late?:
                try await late(&stream)

            case .slow?:
                try await slow(&stream)

            case .keep?:
                try await echo(&stream)
                try? await tools.clock.sleep(until: tools.deadline(after: Self.keepNanoseconds))
                if try await stream.read(using: tools.allowance) != nil {
                    await tools.note(.unexpected)
                }

            case .hold?:
                await hold(&stream)

            case .fill?:
                await fill(&stream)

            case .drop?:
                try await drop(&stream)

            case nil:
                await tools.note(.unexpected)
            }
        } catch {
            return
        }
    }

    // MARK: - Commands

    /// Sends back every byte until the peer ends, and ends too.
    private func echo(_ stream: inout ByteStream) async throws(StreamError) {
        while let bytes = try await stream.read(using: tools.allowance) {
            try await stream.write(bytes)
        }

        try await stream.finish()
    }

    /// Waits for bytes that do not come in time, sleeps while they come, then sends them back: the read
    /// that ran out leaves them for the next.
    private func late(_ stream: inout ByteStream) async throws(StreamError) {
        do throws(StreamError) {
            let deadline = tools.deadline(after: Self.lateWaitNanoseconds)
            _ = try await stream.read(using: tools.allowance, until: deadline, on: tools.clock)
            await tools.note(.unexpected)
        } catch .timedOut {
            await tools.note(.readTimedOut)
        }

        try? await tools.clock.sleep(until: tools.deadline(after: Self.lateSleepNanoseconds))
        try await echo(&stream)
    }

    /// Writes pages of the pattern to a peer whose window is closed, each until a short deadline, and
    /// then the end. No byte may be lost or sent twice, whichever wait runs out.
    private func slow(_ stream: inout ByteStream) async throws(StreamError) {
        for index in 0..<Self.slowPageCount {
            do throws(StreamError) {
                let bytes = try pattern(page: index)
                let deadline = tools.deadline(after: Self.slowWaitNanoseconds)
                try await stream.write(bytes, until: deadline, on: tools.clock)
            } catch .timedOut {
                await tools.note(stream.hasUnsentBytes ? .bytesKept : .writeTimedOut)
            }

            while stream.hasUnsentBytes {
                do throws(StreamError) {
                    let deadline = tools.deadline(after: Self.slowWaitNanoseconds)
                    try await stream.flush(until: deadline, on: tools.clock)
                } catch .timedOut {
                    continue
                }
            }
        }

        try await stream.finish()
    }

    /// Reads until the service is gone. After that the stream gives nothing, whatever comes.
    private func hold(_ stream: inout ByteStream) async {
        do throws(StreamError) {
            while try await stream.read(using: tools.allowance) != nil {}
            await tools.note(.unexpected)
        } catch {
            await tools.note(.readEnded)
        }

        if (try? await stream.read(using: tools.allowance)) != nil {
            await tools.note(.unexpected)
        }
    }

    /// Writes the pattern until the service is gone.
    private func fill(_ stream: inout ByteStream) async {
        do throws(StreamError) {
            var index = 0
            while true {
                try await stream.write(try pattern(page: index))
                index += 1
            }
        } catch {
            await tools.note(.writeEnded)
        }
    }

    /// Writes a few bytes, waits until the connection has them, and faults with the stream open.
    private func drop(_ stream: inout ByteStream) async throws(StreamError) {
        let bytes = try pattern(page: 0, count: Self.dropByteCount)
        try await stream.write(bytes)
        preconditionFailure("the stream probe was told to fail")
    }

    // MARK: - Pattern

    /// The page of the pattern at `page`, its first `count` bytes: the byte at offset `n` of the stream is
    /// `n` modulo 251.
    private func pattern(page: Int, count: Int = PageBuffer.pageByteCount) throws(StreamError) -> StreamBytes {
        var buffer: PageBuffer

        do throws(PageError) {
            buffer = try tools.allowance.take(pages: 1)
        } catch {
            throw .outOfResources
        }

        let start = page * PageBuffer.pageByteCount
        buffer.withMutableBytes { bytes in
            for offset in 0..<count {
                bytes[offset] = UInt8((start + offset) % Self.patternLength)
            }
        }

        return StreamBytes(buffer, count: count)
    }
}
