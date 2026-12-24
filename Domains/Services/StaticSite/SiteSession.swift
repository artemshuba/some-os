import HTTP
import SiteFormat
import Store
import Transport
import someOS

/// One accepted stream of the web server: it reads the head of one request, sends one response, ends
/// its side and reads what the client still sends, so that closing does not reset the connection.
///
/// An actor, so that the stream can move into the task that serves it: the task takes it out once, and
/// uses it alone. A stream it gives up on goes without being finished, which resets the connection.
actor SiteSession {
    /// How long the whole head of the request may take to arrive, from the connection's acceptance.
    private static let headWaitNanoseconds: UInt64 = 10_000_000_000

    /// How long each page of the response may wait for the connection to take it.
    private static let writeWaitNanoseconds: UInt64 = 10_000_000_000

    /// How long a response may take in all: 30 seconds, and one for each page. A slower client would keep a
    /// connection from every other one.
    private static var pace: StreamPace { StreamPace(baseSeconds: 30, bytesPerSecond: 4096) }

    #if SITE_TEST
        /// Where the published files are whose responses the test build gives so little time that a test can wait
        /// for its end.
        private static let hurriedPrefix = "/test/"

        /// The time for those, whatever their size.
        private static var hurriedPace: StreamPace { StreamPace(baseSeconds: 10, bytesPerSecond: .max) }
    #endif

    /// How long the server reads what the client still sends after the response.
    private static let drainWaitNanoseconds: UInt64 = 2_000_000_000

    /// How many bytes the server reads after the response before it gives up on the client.
    private static let drainByteLimit = 65_536

    private var stream: ByteStream?

    /// When the response must have gone, once there is one.
    private var responseEnd: ClockInstant?

    private let tools: SiteTools

    init(_ stream: consuming ByteStream, tools: SiteTools) {
        self.stream = .some(stream)
        self.tools = tools
    }

    /// Answers the stream's request. A stream whose client ends before its head, or that fails, ends as
    /// it is.
    func run() async {
        guard var stream = stream.take() else {
            return
        }

        await serve(&stream)

        // The response let its revision go.
        await tools.shelf?.tidy()
    }

    /// ``run()`` on `stream`.
    private func serve(_ stream: inout ByteStream) async {
        guard let limits = RequestLimits() else { return }
        var parser = RequestHeadParser(limits: limits)
        do throws(StreamError) {
            guard let outcome = try await readHead(of: &stream, into: &parser) else {
                try await stream.finish()
                return
            }

            // A request of the test build breaks the server or the driver before its response, which
            // its client therefore never gets.
            let answer = SiteAnswer(to: outcome, from: await source(for: outcome), builtIn: tools.site)
            await act(on: answer.action)
            try await send(answer, headersOnly: parser.isHeadRequest, on: &stream)
            try await stream.finish()
            await drain(&stream)
        } catch {
            return
        }
    }

    /// Where the response to a request whose head ended in `outcome` is to come from. A refusal needs no file.
    private func source(for outcome: HeadOutcome) async -> SiteSource {
        guard case .complete = outcome else {
            return .builtIn
        }

        return await tools.source()
    }

    // MARK: - Request

    /// Reads the request's head until it is complete or refused, or its time runs out; nil when the
    /// client ends before.
    private func readHead(
        of stream: inout ByteStream, into parser: inout RequestHeadParser
    ) async throws(StreamError) -> HeadOutcome? {
        let deadline = tools.deadline(after: Self.headWaitNanoseconds)
        while true {
            let bytes: StreamBytes?

            do throws(StreamError) {
                bytes = try await stream.read(using: tools.allowance, until: deadline, on: tools.clock)
            } catch .timedOut {
                return .rejected(.requestTimeout)
            }

            guard let bytes else { return nil }

            let outcome = bytes.withBytes { span in
                var outcome = HeadOutcome.needsMore
                var index = 0
                while outcome == .needsMore, index < span.count {
                    outcome = parser.receive(span[index])
                    index += 1
                }

                return outcome
            }

            if outcome != .needsMore { return outcome }
        }
    }

    // MARK: - Response

    /// Sends `answer`, without its content when `headersOnly` is true.
    private func send(
        _ answer: SiteAnswer, headersOnly: Bool, on stream: inout ByteStream
    ) async throws(StreamError) {
        let head = answer.encoded(headersOnly: headersOnly)
        let contentCount = headersOnly ? 0 : answer.storedFile?.file.byteCount ?? 0
        responseEnd = tools.deadline(after: Self.pace(for: answer).nanoseconds(forBytes: contentCount))

        guard let (file, revision) = answer.storedFile else {
            try await send(head, on: &stream)
            return
        }

        // Reading the requested prefix alone cannot tell whether the entry is longer than promised.
        let key = LargeKey(file.contentName)
        guard let length = try? await revision.snapshot.length(of: key), length == file.byteCount else {
            let refusal = SiteAnswer(error: .serviceUnavailable)
            try await send(refusal.encoded(headersOnly: headersOnly), on: &stream)
            return
        }

        guard !headersOnly, length > 0 else {
            try await send(head, on: &stream)
            return
        }

        // A file that cannot be read from its start on is refused in time, while a status can still say so.
        guard var run = await read(file, of: revision, at: 0) else {
            try await send(SiteAnswer(error: .serviceUnavailable).encoded(headersOnly: false), on: &stream)
            return
        }

        try await send(head, on: &stream)
        var offset: UInt64 = 0

        while true {
            offset += UInt64(run.byteCount)
            try await send(run, of: revision, on: &stream)

            guard offset < file.byteCount else { return }

            // The length was promised: a stream that goes without its end is reset, and the client knows.
            guard let next = await read(file, of: revision, at: offset) else { throw .broken }
            run = next
        }
    }

    /// The slowest that the client of `answer` may be.
    private static func pace(for answer: SiteAnswer) -> StreamPace {
        #if SITE_TEST
            if answer.storedFile?.file.path.starts(with: hurriedPrefix.utf8) == true { return hurriedPace }
        #endif

        return pace
    }

    /// The next run of `file` in `revision` from `offset` on, which is before its end; nil when it cannot be read.
    private func read(_ file: SiteFile, of revision: SiteRevision, at offset: UInt64) async -> LargeBytes? {
        let count = Int(min(UInt64(LargeKey.maximumTransferByteCount), file.byteCount - offset))
        let key = LargeKey(file.contentName)

        guard
            let run = try? await revision.snapshot.read(key, at: offset, count: count, using: tools.allowance),
            run.byteCount == count
        else {
            return nil
        }

        return run
    }

    /// Writes `run`, bytes of `revision`, a page at a time, and gives its pages back before the next run takes as
    /// many. A revision that another took the place of long ago is let go in the middle.
    private func send(
        _ run: consuming LargeBytes, of revision: SiteRevision, on stream: inout ByteStream
    ) async throws(StreamError) {
        var start = 0

        while start < run.byteCount {
            guard await tools.shelf?.mayRead(revision, at: tools.clock.now()) == true else { throw .broken }

            let count = min(PageBuffer.pageByteCount, run.byteCount - start)
            let page = try run.withBytes { bytes throws(StreamError) in
                try fill(from: bytes.extracting(start..<start + count))
            }
            try await write(page, on: &stream)
            start += count
        }
    }

    /// Writes the encoded response a page at a time.
    private func send(_ bytes: [UInt8], on stream: inout ByteStream) async throws(StreamError) {
        var start = 0
        while start < bytes.count {
            let count = min(PageBuffer.pageByteCount, bytes.count - start)
            try await write(try fill(from: bytes.span.extracting(start..<start + count)), on: &stream)
            start += count
        }
    }

    /// Writes `page` once the connection takes it. The time for this page may end with that for the response.
    private func write(_ page: consuming StreamBytes, on stream: inout ByteStream) async throws(StreamError) {
        var deadline = tools.deadline(after: Self.writeWaitNanoseconds)

        if let responseEnd {
            deadline = min(deadline, responseEnd)
        }

        try await stream.write(page, until: deadline, on: tools.clock)
    }

    /// A page of the server's that holds `bytes`.
    private func fill(from bytes: Span<UInt8>) throws(StreamError) -> StreamBytes {
        var page: PageBuffer

        do throws(PageError) {
            page = try tools.allowance.take(pages: 1)
        } catch {
            throw .outOfResources
        }

        page.withMutableBytes { target in
            for index in bytes.indices {
                target[index] = bytes[index]
            }
        }

        return StreamBytes(page, count: bytes.count)
    }

    // MARK: - End

    /// Reads and drops what the client still sends, until it ends, for a while and a number of bytes.
    private func drain(_ stream: inout ByteStream) async {
        let deadline = tools.deadline(after: Self.drainWaitNanoseconds)
        var count = 0
        while count < Self.drainByteLimit,
            let bytes = try? await stream.read(using: tools.allowance, until: deadline, on: tools.clock)
        {
            count += bytes.count
        }
    }

    /// Does what the test build's request asked for, before its response.
    private func act(on action: SiteAction) async {
        #if SITE_TEST
            switch action {
            case .none:
                return

            case .faultSite:
                preconditionFailure("the web server was asked to fault")

            case .faultLink:
                await armFaultOfTheDriver()

            case .changeSite:
                guard await tools.shelf?.refusesChanges() == true else {
                    preconditionFailure("the web server could change the published site")
                }
            }
        #endif
    }

    #if SITE_TEST
        /// Asks the kernel to break the network driver at its next transmission, and waits until it is armed,
        /// so that the next thing the server sends breaks it.
        private func armFaultOfTheDriver() async {
            do throws(ChannelError) {
                let armed = try makeChannel(of: Bool.self, capacity: 1)
                try await tools.linkFaults.send(armed.first)
                _ = try await armed.second.receive()
            } catch {
                preconditionFailure("the web server could not ask for a fault of the driver")
            }
        }
    #endif
}
